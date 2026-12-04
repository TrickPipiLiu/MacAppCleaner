import Foundation
import AppKit

/// 本机已安装应用指纹汇总（供孤儿残留扫描进行全盘白名单排他比对）
struct InstalledSystemFootprint {
    let bundleIdentifiers: Set<String>
    let normalizedAppNames: Set<String>
    let teamIdentifiers: Set<String>
}

/// 扫描本机已安装应用并提取图标、体积、签名与 Bundle 元数据
enum AppScanner {

    /// 默认扫描的用户可见应用根目录
    static func standardApplicationDirectories() -> [URL] {
        let home = NSHomeDirectory()
        return [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "\(home)/Applications")
        ]
    }

    /// 扫描所有第三方/用户可见已安装应用
    static func scanInstalledApps(includeAppleAppsInApplicationsFolder: Bool = false) -> [InstalledApp] {
        var foundURLs: [URL] = []
        var seenPaths = Set<String>()

        for rootDir in standardApplicationDirectories() {
            collectAppBundles(in: rootDir, currentDepth: 0, maxDepth: 2, into: &foundURLs, seen: &seenPaths)
        }

        let currentBundleID = Bundle.main.bundleIdentifier?.lowercased()
        var apps: [InstalledApp] = []

        for bundleURL in foundURLs {
            guard let app = inspectSingleAppBundle(at: bundleURL, isInTrash: false) else { continue }
            // 排除清理工具自身，避免误卸载自己
            if let selfID = currentBundleID, app.bundleIdentifier.lowercased() == selfID {
                continue
            }
            if app.name == "MacAppCleaner" {
                continue
            }
            if !includeAppleAppsInApplicationsFolder && app.isAppleProtected {
                continue
            }
            apps.append(app)
        }

        return apps.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// 解析单个 .app 包元数据（支持正常应用及废纸篓内刚拖入的 .app）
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
        let rawName = (plistDict["CFBundleName"] as? String) ?? fallbackName
        let displayName = (plistDict["CFBundleDisplayName"] as? String)
            ?? fm.displayName(atPath: bundleURL.path).replacingOccurrences(of: ".app", with: "")
        let bundleID = (plistDict["CFBundleIdentifier"] as? String) ?? ""
        let shortVersion = (plistDict["CFBundleShortVersionString"] as? String)
            ?? (plistDict["CFBundleVersion"] as? String)
            ?? "未知版本"
        let executableName = plistDict["CFBundleExecutable"] as? String

        let signInfo = CodeSignInspector.inspect(bundleURL: bundleURL)
        let effectiveID = bundleID.isEmpty ? (signInfo.identifier ?? "") : bundleID
        let isAppleProtected = SafetyGuard.isAppleProtectedIdentifier(effectiveID, signingAuthority: signInfo.authorityName)
            || signInfo.isAppleSigned
            || bundleURL.standardizedFileURL.path.hasPrefix("/System/")

        let sizeBytes = SafetyGuard.calculateSizeBytes(at: bundleURL)
        let modDate = (try? bundleURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        icon.size = NSSize(width: 64, height: 64)

        return InstalledApp(
            id: bundleURL.standardizedFileURL.path,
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
            icon: icon
        )
    }

    /// 汇总全盘所有现存应用的指纹（含 /Applications、~/Applications、系统应用及 Spotlight 索引到的外部路径应用），防止孤儿扫描误报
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

        // 结合 Spotlight 索引捕获位于 Homebrew Caskroom 或自定义目录中的现存 .app（排除废纸篓）
        let trashPrefix = "\(NSHomeDirectory())/.Trash/"
        for url in spotlightIndexedAppBundles() {
            let stdPath = url.standardizedFileURL.path
            if !stdPath.hasPrefix(trashPrefix), seen.insert(stdPath).inserted {
                candidateURLs.append(url)
            }
        }

        for url in candidateURLs {
            let plistURL = url.appendingPathComponent("Contents/Info.plist")
            if let data = try? Data(contentsOf: plistURL),
               let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                if let id = dict["CFBundleIdentifier"] as? String, !id.isEmpty {
                    bundleIDs.insert(id.lowercased())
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

            let sign = CodeSignInspector.inspect(bundleURL: url)
            if let tid = sign.teamIdentifier, !tid.isEmpty {
                teamIDs.insert(tid.lowercased())
            }
            if let sid = sign.identifier, !sid.isEmpty {
                bundleIDs.insert(sid.lowercased())
            }
        }

        return InstalledSystemFootprint(
            bundleIdentifiers: bundleIDs,
            normalizedAppNames: appNames,
            teamIdentifiers: teamIDs
        )
    }

    static func normalizeToken(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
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
                // 不再递归进入 .app 内部的子 Helper .app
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
