import Foundation
import AppKit

/// 本机已安装应用指纹汇总（供孤儿残留扫描进行全盘白名单排他比对）
struct InstalledSystemFootprint {
    let bundleIdentifiers: Set<String>
    let normalizedAppNames: Set<String>
    let teamIdentifiers: Set<String>
}

/// 扫描本机已安装应用并提取图标、体积、签名与 Bundle 元数据（多核并发架构）
enum AppScanner {

    private static let workspaceIconLock = NSLock()

    /// 默认扫描的用户可见应用根目录
    static func standardApplicationDirectories() -> [URL] {
        let home = NSHomeDirectory()
        return [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "\(home)/Applications")
        ]
    }

    /// 多核并行扫描所有第三方/用户可见已安装应用
    static func scanInstalledApps(includeAppleAppsInApplicationsFolder: Bool = false) -> [InstalledApp] {
        var foundURLs: [URL] = []
        var seenPaths = Set<String>()

        for rootDir in standardApplicationDirectories() {
            collectAppBundles(in: rootDir, currentDepth: 0, maxDepth: 3, into: &foundURLs, seen: &seenPaths)
        }

        guard !foundURLs.isEmpty else { return [] }

        let currentBundleID = Bundle.main.bundleIdentifier?.lowercased()
        var slots = Array<InstalledApp?>(repeating: nil, count: foundURLs.count)
        let slotsLock = NSLock()

        DispatchQueue.concurrentPerform(iterations: foundURLs.count) { index in
            let bundleURL = foundURLs[index]
            guard let app = inspectSingleAppBundle(at: bundleURL, isInTrash: false) else { return }
            if let selfID = currentBundleID, app.bundleIdentifier.lowercased() == selfID {
                return
            }
            if app.name == "MacAppCleaner" {
                return
            }
            if !includeAppleAppsInApplicationsFolder && app.isAppleProtected {
                return
            }
            slotsLock.lock()
            slots[index] = app
            slotsLock.unlock()
        }

        return slots
            .compactMap { $0 }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// 极速轻量读取本机已装应用的 Bundle ID 与版本号（仅读 Info.plist，< 2ms，不遍历包体积、不调签名框架）
    static func quickInstalledBundleVersions() -> [(bundleIdentifier: String, version: String)] {
        var foundURLs: [URL] = []
        var seenPaths = Set<String>()

        for rootDir in standardApplicationDirectories() {
            collectAppBundles(in: rootDir, currentDepth: 0, maxDepth: 3, into: &foundURLs, seen: &seenPaths)
        }

        var results: [(String, String)] = []
        results.reserveCapacity(foundURLs.count)

        for bundleURL in foundURLs {
            let infoPlistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
            guard let data = try? Data(contentsOf: infoPlistURL),
                  let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let bundleID = dict["CFBundleIdentifier"] as? String,
                  !bundleID.isEmpty else {
                continue
            }
            let version = (dict["CFBundleShortVersionString"] as? String)
                ?? (dict["CFBundleVersion"] as? String)
                ?? ""
            results.append((bundleID, version))
        }
        return results
    }

    /// 解析单个 .app 包元数据（优先读取访达本地化显示名如「微信」「WPS Office」，同时保留英文内部名供双语搜索）
    static func inspectSingleAppBundle(at bundleURL: URL, isInTrash: Bool) -> InstalledApp? {
        let fm = FileManager.default
        guard bundleURL.pathExtension.lowercased() == "app",
              fm.fileExists(atPath: bundleURL.path) else {
            return nil
        }

        let infoPlistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        var plistDict: [String: Any] = [:]
        if let data = try? Data(contentsOf: infoPlistURL),
           let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            plistDict = parsed
        }

        let fallbackName = bundleURL.deletingPathExtension().lastPathComponent
        let rawName = (plistDict["CFBundleDisplayName"] as? String)
            ?? (plistDict["CFBundleName"] as? String)
            ?? fallbackName

        let finderDisplayRaw = fm.displayName(atPath: bundleURL.path)
        let finderClean: String = {
            if finderDisplayRaw.lowercased().hasSuffix(".app") {
                return String(finderDisplayRaw.dropLast(4))
            }
            return finderDisplayRaw
        }()
        let displayName = finderClean.isEmpty ? rawName : finderClean

        let bundleID = (plistDict["CFBundleIdentifier"] as? String) ?? ""
        let shortVersion = (plistDict["CFBundleShortVersionString"] as? String)
            ?? (plistDict["CFBundleVersion"] as? String)
            ?? "未知版本"
        let executableName = plistDict["CFBundleExecutable"] as? String

        // 快速预判系统目录下原生核心应用，免去对 /System 下系统应用做耗时包体积遍历
        let stdPath = bundleURL.standardizedFileURL.path
        if stdPath.hasPrefix("/System/") || SafetyGuard.isAppleProtectedIdentifier(bundleID) {
            workspaceIconLock.lock()
            let sysIcon = NSWorkspace.shared.icon(forFile: bundleURL.path)
            sysIcon.size = NSSize(width: 64, height: 64)
            workspaceIconLock.unlock()

            return InstalledApp(
                id: stdPath,
                name: rawName,
                localizedName: displayName,
                bundleIdentifier: bundleID,
                version: shortVersion,
                executableName: executableName,
                bundleURL: bundleURL,
                bundleSizeBytes: 0,
                lastModified: nil,
                teamIdentifier: nil,
                signingAuthority: "Software Signing",
                isAppleProtected: true,
                isInTrash: isInTrash,
                icon: sysIcon
            )
        }

        let signInfo = CodeSignInspector.inspect(bundleURL: bundleURL)
        let effectiveID = bundleID.isEmpty ? (signInfo.identifier ?? "") : bundleID
        let isAppleProtected = SafetyGuard.isAppleProtectedIdentifier(effectiveID, signingAuthority: signInfo.authorityName)
            || signInfo.isAppleSigned

        // 若已被判定为 Apple 原生系统签名应用且无需纳入第三方卸载列表，无需浪费 I/O 遍历整个包大小
        let sizeBytes: Int64 = isAppleProtected ? 0 : SafetyGuard.calculateSizeBytes(at: bundleURL)
        let modDate = (try? bundleURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let hasMASReceipt = fm.fileExists(atPath: bundleURL.appendingPathComponent("Contents/_MASReceipt/receipt").path)

        workspaceIconLock.lock()
        let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        icon.size = NSSize(width: 64, height: 64)
        workspaceIconLock.unlock()

        return InstalledApp(
            id: stdPath,
            name: rawName,
            localizedName: displayName,
            bundleIdentifier: effectiveID,
            version: shortVersion,
            executableName: executableName,
            bundleURL: bundleURL,
            bundleSizeBytes: sizeBytes,
            lastModified: modDate,
            teamIdentifier: signInfo.teamIdentifier,
            signingAuthority: signInfo.authorityName,
            isAppleProtected: isAppleProtected,
            isInTrash: isInTrash,
            icon: icon,
            hasAppStoreReceipt: hasMASReceipt
        )
    }

    /// 极速汇总全盘所有现存应用的指纹（优先直接解析 Info.plist，仅在缺失 BundleID 时回退调用签名框架，提速 20x）
    static func collectInstalledSystemFootprint() -> InstalledSystemFootprint {
        var bundleIDs = Set<String>()
        var appNames = Set<String>()
        var teamIDs = Set<String>()

        var candidateURLs: [URL] = []
        var seen = Set<String>()

        let baseDirs = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "\(NSHomeDirectory())/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/Library/Application Support")
        ]
        for dir in baseDirs {
            collectAppBundles(in: dir, currentDepth: 0, maxDepth: 2, into: &candidateURLs, seen: &seen)
        }

        let trashPrefix = "\(NSHomeDirectory())/.Trash/"
        for url in spotlightIndexedAppBundles() {
            let stdPath = url.standardizedFileURL.path
            if !stdPath.hasPrefix(trashPrefix), seen.insert(stdPath).inserted {
                candidateURLs.append(url)
            }
        }

        for url in candidateURLs {
            var foundBundleID = false
            let plistURL = url.appendingPathComponent("Contents/Info.plist")
            if let data = try? Data(contentsOf: plistURL),
               let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                if let id = dict["CFBundleIdentifier"] as? String, !id.isEmpty {
                    bundleIDs.insert(id.lowercased())
                    foundBundleID = true
                }
                if let name = dict["CFBundleName"] as? String, !name.isEmpty {
                    appNames.insert(normalizeToken(name))
                }
                if let disp = dict["CFBundleDisplayName"] as? String, !disp.isEmpty {
                    appNames.insert(normalizeToken(disp))
                }
            }
            let folderName = url.deletingPathExtension().lastPathComponent
            appNames.insert(normalizeToken(folderName))

            if !foundBundleID {
                let sign = CodeSignInspector.inspect(bundleURL: url)
                if let tid = sign.teamIdentifier, !tid.isEmpty {
                    teamIDs.insert(tid.lowercased())
                }
                if let sid = sign.identifier, !sid.isEmpty {
                    bundleIDs.insert(sid.lowercased())
                }
            }
        }

        return InstalledSystemFootprint(
            bundleIdentifiers: bundleIDs,
            normalizedAppNames: appNames,
            teamIdentifiers: teamIDs
        )
    }

    static func normalizeToken(_ raw: String) -> String {
        var result = String()
        result.reserveCapacity(raw.utf8.count)
        for ch in raw.lowercased() where ch != " " && ch != "-" && ch != "_" {
            result.append(ch)
        }
        return result
    }

    private static func collectAppBundles(
        in directory: URL,
        currentDepth: Int,
        maxDepth: Int,
        into results: inout [URL],
        seen: inout Set<String>
    ) {
        guard currentDepth <= maxDepth else { return }
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for child in children {
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                continue
            }
            if child.pathExtension.lowercased() == "app" {
                let std = child.standardizedFileURL.path
                if seen.insert(std).inserted {
                    results.append(child)
                }
                continue
            }
            if values?.isDirectory == true, currentDepth < maxDepth {
                collectAppBundles(in: child, currentDepth: currentDepth + 1, maxDepth: maxDepth, into: &results, seen: &seen)
            }
        }
    }

    private static func spotlightIndexedAppBundles() -> [URL] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["kMDItemContentTypeTree == 'com.apple.application-bundle'"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8) else {
            return []
        }

        return text
            .split(whereSeparator: \.isNewline)
            .map { URL(fileURLWithPath: String($0)) }
            .filter { $0.pathExtension.lowercased() == "app" && !$0.path.contains(".app/Contents/") }
    }
}
