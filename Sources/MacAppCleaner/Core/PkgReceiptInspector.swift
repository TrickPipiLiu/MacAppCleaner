import Foundation

/// 安装包收据摘要结构
struct PkgReceiptMetadata {
    let packageIdentifier: String
    let packageVersion: String
    let installPrefixPath: String
    let plistURL: URL
    let bomURL: URL
}

/// 解析 /var/db/receipts 安装收据与系统级守护进程关联信息
enum PkgReceiptInspector {

    static let receiptsDirectory = URL(fileURLWithPath: "/var/db/receipts")

    static func loadAllThirdPartyReceipts() -> [PkgReceiptMetadata] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: receiptsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [PkgReceiptMetadata] = []
        for fileURL in contents where fileURL.pathExtension.lowercased() == "plist" {
            let baseName = fileURL.deletingPathExtension().lastPathComponent
            if SafetyGuard.isAppleProtectedIdentifier(baseName) {
                continue
            }
            guard let data = try? Data(contentsOf: fileURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                continue
            }

            let pkgID = (plist["PackageIdentifier"] as? String) ?? baseName
            if SafetyGuard.isAppleProtectedIdentifier(pkgID) {
                continue
            }
            let pkgVersion = (plist["PackageVersion"] as? String) ?? ""
            let prefixPath = (plist["InstallPrefixPath"] as? String) ?? "/"
            let bomURL = receiptsDirectory.appendingPathComponent(baseName + ".bom")

            results.append(
                PkgReceiptMetadata(
                    packageIdentifier: pkgID,
                    packageVersion: pkgVersion,
                    installPrefixPath: prefixPath,
                    plistURL: fileURL,
                    bomURL: bomURL
                )
            )
        }
        return results
    }

    /// 查找与目标应用关联的 .pkg 收据及专属组件（识别同厂商多软件套件共享组件并降级为不默认勾选）
    static func findAssociatedReceiptItems(
        for app: InstalledApp,
        otherInstalledApps: [InstalledApp] = []
    ) -> [LeftoverItem] {
        let bundleIDLower = app.bundleIdentifier.lowercased()
        guard !bundleIDLower.isEmpty, !SafetyGuard.isAppleProtectedIdentifier(bundleIDLower) else {
            return []
        }

        let receipts = loadAllThirdPartyReceipts()
        let domainParts = bundleIDLower.split(separator: ".").map(String.init)
        let vendorPrefix: String? = domainParts.count >= 2 ? "\(domainParts[0]).\(domainParts[1])." : nil

        let hasSameVendorSiblingInstalled: Bool = {
            guard let vp = vendorPrefix else { return false }
            return otherInstalledApps.contains { sib in
                sib.id != app.id && sib.bundleIdentifier.lowercased().hasPrefix(vp)
            }
        }()

        var items: [LeftoverItem] = []
        var seenPaths = Set<String>()

        for receipt in receipts {
            let pkgLower = receipt.packageIdentifier.lowercased()
            let exactMatch = (pkgLower == bundleIDLower) || pkgLower.hasPrefix(bundleIDLower + ".")

            var bomContainsAppBundle = false
            var bomRelatedPaths: [URL] = []

            if exactMatch || (vendorPrefix != nil && pkgLower.hasPrefix(vendorPrefix!)) {
                let bomFiles = readBomTopLevelTargets(receipt: receipt, appBundleName: app.bundleURL.lastPathComponent)
                bomContainsAppBundle = bomFiles.containsAppBundle
                if exactMatch || bomContainsAppBundle {
                    bomRelatedPaths = bomFiles.safeAuxiliaryPaths
                }
            }

            guard exactMatch || bomContainsAppBundle else { continue }

            let receiptConfidence: MatchConfidence = exactMatch ? .exact : (hasSameVendorSiblingInstalled ? .heuristic : .high)
            let reason = exactMatch
                ? "安装包收据 ID 精确匹配 (\(receipt.packageIdentifier))"
                : (hasSameVendorSiblingInstalled
                    ? "包含于套件收据 \(receipt.packageIdentifier)，本机仍有同厂商应用在用，默认不勾选"
                    : "安装包 .bom 清单包含 \(app.bundleURL.lastPathComponent)")

            for receiptFile in [receipt.plistURL, receipt.bomURL] where FileManager.default.fileExists(atPath: receiptFile.path) {
                guard SafetyGuard.isSafeToTrash(receiptFile),
                      seenPaths.insert(receiptFile.standardizedFileURL.path).inserted else { continue }
                items.append(
                    LeftoverItem(
                        id: receiptFile.standardizedFileURL.path,
                        url: receiptFile,
                        category: .pkgReceipts,
                        confidence: receiptConfidence,
                        matchReason: reason,
                        sizeBytes: SafetyGuard.calculateSizeBytes(at: receiptFile),
                        requiresAdmin: SafetyGuard.requiresAdminToModify(receiptFile),
                        isSelected: receiptConfidence.defaultSelected
                    )
                )
            }

            for payloadURL in bomRelatedPaths where FileManager.default.fileExists(atPath: payloadURL.path) {
                guard SafetyGuard.isSafeToTrash(payloadURL),
                      seenPaths.insert(payloadURL.standardizedFileURL.path).inserted else { continue }
                let payloadNameLower = payloadURL.lastPathComponent.lowercased()
                let isExclusivelyAppOwned = payloadNameLower.hasPrefix(bundleIDLower)
                let payloadConfidence: MatchConfidence = (!hasSameVendorSiblingInstalled || isExclusivelyAppOwned) ? .high : .heuristic
                items.append(
                    LeftoverItem(
                        id: payloadURL.standardizedFileURL.path,
                        url: payloadURL,
                        category: .pkgInstalledPayload,
                        confidence: payloadConfidence,
                        matchReason: payloadConfidence == .heuristic
                            ? "由套件收据写入，可能与同厂商其他已装应用共享，默认不勾选"
                            : "由安装收据 \(receipt.packageIdentifier) 写入的应用专属组件",
                        sizeBytes: SafetyGuard.calculateSizeBytes(at: payloadURL),
                        requiresAdmin: SafetyGuard.requiresAdminToModify(payloadURL),
                        isSelected: payloadConfidence.defaultSelected
                    )
                )
            }
        }

        return items
    }

    private static func readBomTopLevelTargets(
        receipt: PkgReceiptMetadata,
        appBundleName: String
    ) -> (containsAppBundle: Bool, safeAuxiliaryPaths: [URL]) {
        guard FileManager.default.fileExists(atPath: receipt.bomURL.path) else {
            return (false, [])
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lsbom")
        process.arguments = ["-pf", receipt.bomURL.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return (false, [])
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            return (false, [])
        }

        let prefix = receipt.installPrefixPath == "/" ? "" : receipt.installPrefixPath
        var containsApp = false
        var auxSet = Set<URL>()

        let allowedAuxPrefixes = [
            "/Library/LaunchDaemons/",
            "/Library/LaunchAgents/",
            "/Library/PrivilegedHelperTools/"
        ]

        for rawLine in output.split(whereSeparator: \.isNewline) {
            var rel = String(rawLine)
            if rel.hasPrefix("./") {
                rel.removeFirst(2)
            } else if rel == "." {
                continue
            }
            let fullPath: String
            if prefix.isEmpty {
                fullPath = "/" + rel
            } else if prefix.hasSuffix("/") {
                fullPath = prefix + rel
            } else {
                fullPath = prefix + "/" + rel
            }

            if fullPath.contains("/\(appBundleName)/") || fullPath.hasSuffix("/\(appBundleName)") {
                containsApp = true
            }

            for auxPrefix in allowedAuxPrefixes where fullPath.hasPrefix(auxPrefix) {
                let sub = String(fullPath.dropFirst(auxPrefix.count))
                if let topItem = sub.split(separator: "/").first {
                    let candidateURL = URL(fileURLWithPath: auxPrefix + String(topItem))
                    if SafetyGuard.isSafeToTrash(candidateURL) {
                        auxSet.insert(candidateURL)
                    }
                }
            }
        }

        return (containsApp, Array(auxSet))
    }

    static func scanSystemServicesAndReceipts(installedApps: [InstalledApp]) -> [SystemServiceEntry] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var entries: [SystemServiceEntry] = []

        let plistLocations: [(URL, SystemServiceEntry.EntryKind)] = [
            (URL(fileURLWithPath: "\(home)/Library/LaunchAgents"), .userAgent),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .systemAgent),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .systemDaemon)
        ]

        for (dirURL, kind) in plistLocations {
            guard let files = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for fileURL in files where fileURL.pathExtension.lowercased() == "plist" {
                let baseID = fileURL.deletingPathExtension().lastPathComponent
                if SafetyGuard.isAppleProtectedIdentifier(baseID) || !SafetyGuard.isSafeToTrash(fileURL) {
                    continue
                }

                let parsed = parseLaunchdPlist(at: fileURL)
                let label = parsed.label ?? baseID
                if SafetyGuard.isAppleProtectedIdentifier(label) {
                    continue
                }

                let execPath = parsed.executablePath
                let execExists: Bool = {
                    guard let p = execPath, !p.isEmpty else { return true }
                    return fm.fileExists(atPath: p)
                }()

                let ownerApp = matchOwnerApp(identifier: label, executablePath: execPath, installedApps: installedApps)
                entries.append(
                    SystemServiceEntry(
                        id: fileURL.standardizedFileURL.path,
                        label: label,
                        kind: kind,
                        fileURL: fileURL,
                        companionURLs: [],
                        targetExecutablePath: execPath,
                        executableExists: execExists,
                        matchedAppName: ownerApp?.displayName,
                        sizeBytes: SafetyGuard.calculateSizeBytes(at: fileURL),
                        requiresAdmin: SafetyGuard.requiresAdminToModify(fileURL),
                        isSelected: false
                    )
                )
            }
        }

        let helperDir = URL(fileURLWithPath: "/Library/PrivilegedHelperTools")
        if let helpers = try? fm.contentsOfDirectory(at: helperDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for fileURL in helpers {
                let name = fileURL.lastPathComponent
                if SafetyGuard.isAppleProtectedIdentifier(name) || !SafetyGuard.isSafeToTrash(fileURL) {
                    continue
                }
                let ownerApp = matchOwnerApp(identifier: name, executablePath: fileURL.path, installedApps: installedApps)
                entries.append(
                    SystemServiceEntry(
                        id: fileURL.standardizedFileURL.path,
                        label: name,
                        kind: .privilegedHelper,
                        fileURL: fileURL,
                        companionURLs: [],
                        targetExecutablePath: fileURL.path,
                        executableExists: true,
                        matchedAppName: ownerApp?.displayName,
                        sizeBytes: SafetyGuard.calculateSizeBytes(at: fileURL),
                        requiresAdmin: SafetyGuard.requiresAdminToModify(fileURL),
                        isSelected: false
                    )
                )
            }
        }

        for receipt in loadAllThirdPartyReceipts() {
            guard SafetyGuard.isSafeToTrash(receipt.plistURL) else { continue }
            let ownerApp = matchOwnerApp(identifier: receipt.packageIdentifier, executablePath: nil, installedApps: installedApps)
            var companions: [URL] = []
            var totalBytes = SafetyGuard.calculateSizeBytes(at: receipt.plistURL)
            if fm.fileExists(atPath: receipt.bomURL.path) {
                companions.append(receipt.bomURL)
                totalBytes += SafetyGuard.calculateSizeBytes(at: receipt.bomURL)
            }

            entries.append(
                SystemServiceEntry(
                    id: receipt.plistURL.standardizedFileURL.path,
                    label: receipt.packageIdentifier,
                    kind: .pkgReceipt,
                    fileURL: receipt.plistURL,
                    companionURLs: companions,
                    targetExecutablePath: receipt.installPrefixPath,
                    executableExists: true,
                    matchedAppName: ownerApp?.displayName,
                    sizeBytes: totalBytes,
                    requiresAdmin: true,
                    isSelected: false
                )
            )
        }

        return entries.sorted { lhs, rhs in
            if lhs.isOrphaned != rhs.isOrphaned {
                return lhs.isOrphaned && !rhs.isOrphaned
            }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }

    static func parseLaunchdPlist(at url: URL) -> (label: String?, executablePath: String?) {
        guard let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return (nil, nil)
        }
        let label = dict["Label"] as? String
        if let program = dict["Program"] as? String, !program.isEmpty {
            return (label, program)
        }
        if let args = dict["ProgramArguments"] as? [String], let first = args.first, !first.isEmpty {
            return (label, first)
        }
        return (label, nil)
    }

    private static func matchOwnerApp(
        identifier: String,
        executablePath: String?,
        installedApps: [InstalledApp]
    ) -> InstalledApp? {
        let lowerID = identifier.lowercased()

        if let execPath = executablePath {
            for app in installedApps {
                if execPath.hasPrefix(app.bundleURL.path + "/") || execPath == app.bundleURL.path {
                    return app
                }
            }
        }

        for app in installedApps {
            let appID = app.bundleIdentifier.lowercased()
            guard !appID.isEmpty else { continue }
            if lowerID == appID || lowerID.hasPrefix(appID + ".") || appID.hasPrefix(lowerID + ".") {
                return app
            }
        }
        return nil
    }
}
