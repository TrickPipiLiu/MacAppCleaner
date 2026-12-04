import Foundation

/// 多维指纹关联残留扫描引擎
enum LeftoverScanner {

    private struct SearchTarget {
        let directory: URL
        let category: LeftoverCategory
    }

    static func scanLeftovers(
        for app: InstalledApp,
        includeAppBundleItself: Bool,
        otherInstalledApps: [InstalledApp] = []
    ) -> [LeftoverItem] {
        if app.isAppleProtected {
            return []
        }

        let fm = FileManager.default
        let home = NSHomeDirectory()
        var results: [LeftoverItem] = []
        var seenPaths = Set<String>()

        func appendCandidate(url: URL, category: LeftoverCategory, confidence: MatchConfidence, reason: String) {
            let stdPath = url.standardizedFileURL.path
            guard fm.fileExists(atPath: stdPath),
                  SafetyGuard.isSafeToTrash(url),
                  seenPaths.insert(stdPath).inserted else {
                return
            }
            let size = SafetyGuard.calculateSizeBytes(at: url)
            let needsAdmin = SafetyGuard.requiresAdminToModify(url)
            results.append(
                LeftoverItem(
                    id: stdPath,
                    url: url,
                    category: category,
                    confidence: confidence,
                    matchReason: reason,
                    sizeBytes: size,
                    requiresAdmin: needsAdmin,
                    isSelected: confidence.defaultSelected
                )
            )
        }

        if includeAppBundleItself && !app.isInTrash {
            appendCandidate(
                url: app.bundleURL,
                category: .appBundle,
                confidence: .exact,
                reason: "目标应用主程序包"
            )
        }

        let bundleID = app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleIDLower = bundleID.lowercased()
        let teamIDLower = app.teamIdentifier?.lowercased()

        let siblingBundleIDs: Set<String> = Set(
            otherInstalledApps
                .map { $0.bundleIdentifier.lowercased() }
                .filter { !$0.isEmpty && $0 != bundleIDLower }
        )

        var exactSafeNames = Set<String>()
        for candidateName in [
            app.name,
            app.localizedName,
            app.bundleURL.deletingPathExtension().lastPathComponent
        ] {
            let trimmed = candidateName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !SafetyGuard.isUnsafeGenericOrVendorName(trimmed) {
                exactSafeNames.insert(trimmed.lowercased())
                let compact = AppScanner.normalizeToken(trimmed)
                if compact.count >= 4 && !SafetyGuard.isUnsafeGenericOrVendorName(compact) {
                    exactSafeNames.insert(compact)
                }
            }
        }

        let targets: [SearchTarget] = [
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Application Support"), category: .appSupport),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Application Support"), category: .appSupport),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Caches"), category: .caches),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Caches"), category: .caches),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Preferences"), category: .preferences),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Preferences/ByHost"), category: .preferences),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Preferences"), category: .preferences),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Containers"), category: .containers),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Group Containers"), category: .groupContainers),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Saved Application State"), category: .savedState),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/HTTPStorages"), category: .httpWebKit),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/WebKit"), category: .httpWebKit),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Logs"), category: .logsAndCrash),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/Logs/DiagnosticReports"), category: .logsAndCrash),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/Logs"), category: .logsAndCrash),
            SearchTarget(directory: URL(fileURLWithPath: "\(home)/Library/LaunchAgents"), category: .launchAgents),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/LaunchAgents"), category: .launchAgents),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/LaunchDaemons"), category: .launchDaemons),
            SearchTarget(directory: URL(fileURLWithPath: "/Library/PrivilegedHelperTools"), category: .privilegedHelpers)
        ]

        for target in targets {
            guard let children = try? fm.contentsOfDirectory(
                at: target.directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for itemURL in children {
                let itemName = itemURL.lastPathComponent
                let itemLower = itemName.lowercased()

                if SafetyGuard.isAppleProtectedIdentifier(itemLower) {
                    continue
                }

                if (target.category == .appSupport || target.category == .caches || target.category == .logsAndCrash),
                   SafetyGuard.sharedVendorFolderNames.contains(itemLower) {
                    inspectInsideSharedVendorFolder(
                        vendorDir: itemURL,
                        category: target.category,
                        exactSafeNames: exactSafeNames,
                        bundleIDLower: bundleIDLower,
                        appendCandidate: appendCandidate
                    )
                    continue
                }

                if belongsToAnotherSiblingApp(itemLower: itemLower, targetBundleID: bundleIDLower, siblingBundleIDs: siblingBundleIDs) {
                    continue
                }

                if !bundleIDLower.isEmpty {
                    if itemLower == bundleIDLower
                        || itemLower == "\(bundleIDLower).plist"
                        || itemLower == "\(bundleIDLower).savedstate"
                        || itemLower == "\(bundleIDLower).binarycookies"
                        || itemLower.hasPrefix("\(bundleIDLower).") {
                        appendCandidate(
                            url: itemURL,
                            category: target.category,
                            confidence: .exact,
                            reason: "匹配应用唯一标识符 (\(bundleID))"
                        )
                        continue
                    }

                    if target.category == .groupContainers {
                        if itemLower == "group.\(bundleIDLower)" || itemLower.hasPrefix("group.\(bundleIDLower).") {
                            appendCandidate(
                                url: itemURL,
                                category: .groupContainers,
                                confidence: .exact,
                                reason: "匹配应用专属 Group Container"
                            )
                            continue
                        }
                        if let tid = teamIDLower, !tid.isEmpty {
                            if itemLower == "\(tid).\(bundleIDLower)" || itemLower.hasPrefix("\(tid).\(bundleIDLower).") {
                                appendCandidate(
                                    url: itemURL,
                                    category: .groupContainers,
                                    confidence: .exact,
                                    reason: "匹配签名团队 ID (\(app.teamIdentifier ?? "")) 与 Bundle ID"
                                )
                                continue
                            }
                            if itemLower.hasPrefix("\(tid).") {
                                let otherHasSameTeam = otherInstalledApps.contains {
                                    $0.id != app.id && $0.teamIdentifier?.lowercased() == tid
                                }
                                if !otherHasSameTeam {
                                    appendCandidate(
                                        url: itemURL,
                                        category: .groupContainers,
                                        confidence: .heuristic,
                                        reason: "同开发者团队签名容器 (\(app.teamIdentifier ?? ""))，请确认是否独享"
                                    )
                                }
                                continue
                            }
                        }
                    }
                }

                if (target.category == .launchAgents || target.category == .launchDaemons),
                   itemLower.hasSuffix(".plist") {
                    let parsed = PkgReceiptInspector.parseLaunchdPlist(at: itemURL)
                    if let execPath = parsed.executablePath,
                       execPath.hasPrefix(app.bundleURL.path + "/") {
                        appendCandidate(
                            url: itemURL,
                            category: target.category,
                            confidence: .exact,
                            reason: "服务启动路径直接指向 \(app.bundleURL.lastPathComponent)"
                        )
                        continue
                    }
                }

                let baseNameWithoutPlist = itemLower.hasSuffix(".plist")
                    ? String(itemLower.dropLast(6))
                    : itemLower
                let normalizedBase = AppScanner.normalizeToken(baseNameWithoutPlist)

                if exactSafeNames.contains(baseNameWithoutPlist) || exactSafeNames.contains(normalizedBase) {
                    appendCandidate(
                        url: itemURL,
                        category: target.category,
                        confidence: .high,
                        reason: "目录或配置文件名与应用名称一致"
                    )
                    continue
                }

                if target.directory.lastPathComponent == "DiagnosticReports" {
                    for safeName in exactSafeNames where safeName.count >= 4 {
                        if itemLower.hasPrefix(safeName + "-") || itemLower.hasPrefix(safeName + "_") {
                            appendCandidate(
                                url: itemURL,
                                category: .logsAndCrash,
                                confidence: .high,
                                reason: "应用历史崩溃诊断日志"
                            )
                            break
                        }
                    }
                    continue
                }

                if !bundleIDLower.isEmpty {
                    let parts = bundleIDLower.split(separator: ".").map(String.init)
                    if parts.count >= 3 {
                        let baseVendorAppPrefix = "\(parts[0]).\(parts[1]).\(parts[2])"
                        if baseVendorAppPrefix.count >= 10,
                           itemLower.hasPrefix(baseVendorAppPrefix),
                           !SafetyGuard.sharedVendorFolderNames.contains(parts[1]) {
                            appendCandidate(
                                url: itemURL,
                                category: target.category,
                                confidence: .heuristic,
                                reason: "共享域名前缀 (\(baseVendorAppPrefix))，默认不勾选请人工核实"
                            )
                        }
                    }
                }
            }
        }

        // 传入同机其他已装应用，防止将多软件套件共享的守护组件默认勾选
        let receiptItems = PkgReceiptInspector.findAssociatedReceiptItems(
            for: app,
            otherInstalledApps: otherInstalledApps
        )
        for rItem in receiptItems {
            if seenPaths.insert(rItem.url.standardizedFileURL.path).inserted {
                results.append(rItem)
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.category == .appBundle && rhs.category != .appBundle { return true }
            if rhs.category == .appBundle && lhs.category != .appBundle { return false }
            if lhs.confidence != rhs.confidence {
                return lhs.confidence < rhs.confidence
            }
            return lhs.sizeBytes > rhs.sizeBytes
        }
    }

    private static func inspectInsideSharedVendorFolder(
        vendorDir: URL,
        category: LeftoverCategory,
        exactSafeNames: Set<String>,
        bundleIDLower: String,
        appendCandidate: (URL, LeftoverCategory, MatchConfidence, String) -> Void
    ) {
        guard !exactSafeNames.isEmpty else { return }
        guard let subItems = try? FileManager.default.contentsOfDirectory(
            at: vendorDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let lastSegmentOfBundleID = bundleIDLower.split(separator: ".").last.map(String.init) ?? ""

        for subURL in subItems {
            let subName = subURL.lastPathComponent.lowercased()
            let normalizedSub = AppScanner.normalizeToken(subName)

            if exactSafeNames.contains(subName) || exactSafeNames.contains(normalizedSub) {
                appendCandidate(
                    subURL,
                    category,
                    .high,
                    "共享厂商目录 (\(vendorDir.lastPathComponent)) 下的专属应用子目录"
                )
                continue
            }

            for safeName in exactSafeNames where safeName.count >= 4 {
                if normalizedSub.hasPrefix(safeName) {
                    let suffix = String(normalizedSub.dropFirst(safeName.count))
                    if !suffix.isEmpty && suffix.allSatisfy({ $0.isNumber || $0 == "." }) {
                        appendCandidate(
                            subURL,
                            category,
                            .high,
                            "共享厂商目录 (\(vendorDir.lastPathComponent)) 下的带版本号专属目录"
                        )
                        break
                    }
                }
            }

            if lastSegmentOfBundleID.count >= 5 && subName == lastSegmentOfBundleID {
                appendCandidate(
                    subURL,
                    category,
                    .heuristic,
                    "共享厂商目录下疑似子目录，建议核对后再勾选"
                )
            }
        }
    }

    private static func belongsToAnotherSiblingApp(
        itemLower: String,
        targetBundleID: String,
        siblingBundleIDs: Set<String>
    ) -> Bool {
        for sib in siblingBundleIDs {
            if itemLower == sib || itemLower == "\(sib).plist" || itemLower.hasPrefix("\(sib).") {
                if targetBundleID.isEmpty || !sib.hasPrefix(targetBundleID + ".") {
                    return true
                }
            }
        }
        return false
    }
}
