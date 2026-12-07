import Foundation
import AppKit

/// JetBrains 版本目录解析结果
struct JetBrainsVersionedDir: Equatable {
    let productKey: String       // 例如 "rider"
    let displayName: String      // 例如 "JetBrains Rider"
    let versionString: String    // 例如 "2025.3"
    let versionParts: [Int]      // 例如 [2025, 3]
}

/// 开发者专属缓存扫描汇总结果
struct DevCacheScanReport {
    let items: [DevCacheItem]
    let protectedJetBrainsConfigs: [String] // 自动锁定保护的当前最新版配置目录说明
}

/// 开发者专属缓存扫描引擎（覆盖 JetBrains Rider/IDE 历史旧版本、SwiftPM、CocoaPods、Homebrew、npm/Yarn/pnpm 与 NuGet HTTP 缓存）
enum DevCacheScanner {

    /// JetBrains 已知产品目录前缀表（按前缀从长到短排列以确保优先匹配 PyCharmCE / IntelliJIdea）
    private static let jetBrainsProducts: [(prefix: String, key: String, displayName: String, bundleIDHint: String)] = [
        ("IntelliJIdea", "intellijidea", "IntelliJ IDEA Ultimate", "com.jetbrains.intellij"),
        ("AndroidStudio", "androidstudio", "Android Studio", "com.google.android.studio"),
        ("PyCharmCE", "pycharmce", "PyCharm Community", "com.jetbrains.pycharm.ce"),
        ("RustRover", "rustrover", "JetBrains RustRover", "com.jetbrains.rustrover"),
        ("DataGrip", "datagrip", "JetBrains DataGrip", "com.jetbrains.datagrip"),
        ("WebStorm", "webstorm", "JetBrains WebStorm", "com.jetbrains.WebStorm"),
        ("PhpStorm", "phpstorm", "JetBrains PhpStorm", "com.jetbrains.PhpStorm"),
        ("RubyMine", "rubymine", "JetBrains RubyMine", "com.jetbrains.rubymine"),
        ("PyCharm", "pycharm", "JetBrains PyCharm", "com.jetbrains.pycharm"),
        ("AppCode", "appcode", "JetBrains AppCode", "com.jetbrains.AppCode"),
        ("IdeaIC", "ideaic", "IntelliJ IDEA Community", "com.jetbrains.intellij.ce"),
        ("GoLand", "goland", "JetBrains GoLand", "com.jetbrains.goland"),
        ("Rider", "rider", "JetBrains Rider", "com.jetbrains.rider"),
        ("CLion", "clion", "JetBrains CLion", "com.jetbrains.CLion")
    ]

    private struct PendingDevCacheCandidate {
        let stdPath: String
        let url: URL
        let title: String
        let subtitle: String
        let ecosystem: DevCacheEcosystem
        let tier: DevCacheSafetyTier
        let isRunning: Bool
        let selected: Bool
    }

    /// 解析如 "Rider2024.3"、"Rider2025.3.1" 的目录名
    static func parseJetBrainsDirectoryName(_ dirName: String) -> JetBrainsVersionedDir? {
        let trimmed = dirName.trimmingCharacters(in: .whitespacesAndNewlines)
        for prod in jetBrainsProducts {
            if trimmed.lowercased().hasPrefix(prod.prefix.lowercased()) {
                let rawVersion = String(trimmed.dropFirst(prod.prefix.count))
                guard let firstChar = rawVersion.first, firstChar.isNumber else { continue }
                let cleanPrefix = rawVersion.prefix { $0.isNumber || $0 == "." }
                let parts = cleanPrefix.split(separator: ".").compactMap { Int($0) }
                guard !parts.isEmpty else { continue }
                return JetBrainsVersionedDir(
                    productKey: prod.key,
                    displayName: prod.displayName,
                    versionString: String(cleanPrefix),
                    versionParts: parts
                )
            }
        }
        return nil
    }

    /// 语义化版本号数组比较（如 [2024, 3] < [2025, 1]；[2025, 3] < [2025, 3, 1]）
    static func compareVersions(_ lhs: [Int], _ rhs: [Int]) -> ComparisonResult {
        let count = max(lhs.count, rhs.count)
        for i in 0..<count {
            let l = i < lhs.count ? lhs[i] : 0
            let r = i < rhs.count ? rhs[i] : 0
            if l < r { return .orderedAscending }
            if l > r { return .orderedDescending }
        }
        return .orderedSame
    }

    /// 执行全量开发者缓存扫描（先极速收集候选，再多核并发统计 C 级 fts 目录体积）
    static func scanAllDeveloperCaches(
        runningBundleIDs: Set<String>,
        ignoreManager: UserIgnoreListManager = .shared
    ) -> DevCacheScanReport {
        let home = NSHomeDirectory()
        let fm = FileManager.default
        var pending: [PendingDevCacheCandidate] = []
        var protectedNotes: [String] = []
        var seenPaths = Set<String>()

        func enqueueCandidate(
            url: URL,
            title: String,
            subtitle: String,
            ecosystem: DevCacheEcosystem,
            tier: DevCacheSafetyTier,
            isRunning: Bool = false,
            overrideSelected: Bool? = nil
        ) {
            let stdPath = url.standardizedFileURL.path
            guard fm.fileExists(atPath: stdPath),
                  !ignoreManager.isIgnored(url: url),
                  SafetyGuard.isSafeToTrash(url),
                  seenPaths.insert(stdPath).inserted else {
                return
            }
            let selected = overrideSelected ?? (tier.defaultSelected && !isRunning)
            pending.append(
                PendingDevCacheCandidate(
                    stdPath: stdPath,
                    url: url,
                    title: title,
                    subtitle: subtitle,
                    ecosystem: ecosystem,
                    tier: tier,
                    isRunning: isRunning,
                    selected: selected
                )
            )
        }

        // 1. JetBrains Rider 及同家族 IDE 智能多版本扫描
        scanJetBrainsDirectories(
            home: home,
            runningBundleIDs: runningBundleIDs,
            appendItem: enqueueCandidate,
            protectedNotes: &protectedNotes
        )

        // 2. SwiftPM / CocoaPods / Xcode 构建缓存
        let swiftPMCacheURL = URL(fileURLWithPath: "\(home)/Library/Caches/org.swift.swiftpm")
        enqueueCandidate(
            url: swiftPMCacheURL,
            title: "Swift Package Manager 远程仓库与构建缓存",
            subtitle: "清理 ~/Library/Caches/org.swift.swiftpm 克隆缓存，完整保留镜像源与证书指纹配置",
            ecosystem: .swiftAndPods,
            tier: .safeReclaim
        )

        let cocoaPodsCacheURL = URL(fileURLWithPath: "\(home)/Library/Caches/CocoaPods")
        enqueueCandidate(
            url: cocoaPodsCacheURL,
            title: "CocoaPods Pods 下载压缩包缓存",
            subtitle: "清理历史下载的第三方库归档，不影响项目 Pods 目录与 ~/.cocoapods/repos 索引",
            ecosystem: .swiftAndPods,
            tier: .safeReclaim
        )

        let xcodeRunning = runningBundleIDs.contains("com.apple.dt.xcode")
        let derivedDataURL = URL(fileURLWithPath: "\(home)/Library/Developer/Xcode/DerivedData")
        enqueueCandidate(
            url: derivedDataURL,
            title: "Xcode DerivedData 编译中间产物与索引",
            subtitle: "清理安全且不伤工程源码，但下次打开 Xcode 编译需要重新全量构建（默认不勾选）",
            ecosystem: .swiftAndPods,
            tier: .currentVersionIndex,
            isRunning: xcodeRunning
        )

        // 3. Homebrew 下载与安装包缓存
        let homebrewCacheURL = URL(fileURLWithPath: "\(home)/Library/Caches/Homebrew")
        enqueueCandidate(
            url: homebrewCacheURL,
            title: "Homebrew Bottle / 源码包与 Cask 安装包缓存",
            subtitle: "仅清理已安装完成后遗留的 .tar.gz、Bottle 与 .dmg/.pkg 下载包，绝不触碰 /opt/homebrew 已安装工具",
            ecosystem: .homebrew,
            tier: .safeReclaim
        )

        // 4. npm（精细定位 _cacache 与 _logs，严禁破坏 ~/.npmrc 登录凭证）及 Yarn / pnpm
        let npmCacacheURL = URL(fileURLWithPath: "\(home)/.npm/_cacache")
        enqueueCandidate(
            url: npmCacacheURL,
            title: "npm 内容寻址包缓存 (~/.npm/_cacache)",
            subtitle: "仅清理 npm install 缓存的压缩包块，100% 保留 ~/.npmrc 镜像源配置与私有仓库登录 Token",
            ecosystem: .nodeFrontend,
            tier: .safeReclaim
        )

        let npmLogsURL = URL(fileURLWithPath: "\(home)/.npm/_logs")
        enqueueCandidate(
            url: npmLogsURL,
            title: "npm 历史调试日志 (~/.npm/_logs)",
            subtitle: "历史构建失败遗留的 debug.log 日志文件",
            ecosystem: .nodeFrontend,
            tier: .safeReclaim
        )

        let yarnCacheURL = URL(fileURLWithPath: "\(home)/Library/Caches/Yarn")
        enqueueCandidate(
            url: yarnCacheURL,
            title: "Yarn 全局离线包缓存",
            subtitle: "清理 Yarn 历史版本离线压缩包缓存，不影响各项目内的 node_modules",
            ecosystem: .nodeFrontend,
            tier: .safeReclaim
        )

        let pnpmCacheURL = URL(fileURLWithPath: "\(home)/Library/Caches/pnpm")
        enqueueCandidate(
            url: pnpmCacheURL,
            title: "pnpm 下载与元数据缓存",
            subtitle: "清理 ~/Library/Caches/pnpm 中的网络请求与元数据缓存",
            ecosystem: .nodeFrontend,
            tier: .safeReclaim
        )

        // 5. .NET / NuGet HTTP 接口缓存（专门针对 Rider / .NET 开发者，保护本地 packages 库不被误清空）
        for nugetSub in ["v3-cache", "http-cache"] {
            let nugetHttpURL = URL(fileURLWithPath: "\(home)/.local/share/NuGet/\(nugetSub)")
            enqueueCandidate(
                url: nugetHttpURL,
                title: "NuGet HTTP 源元数据缓存 (\(nugetSub))",
                subtitle: "清理 NuGet 远程包列表响应缓存，完整保留 ~/.nuget/packages 本地程序集免重复下载",
                ecosystem: .dotnetNuget,
                tier: .safeReclaim
            )
        }

        guard !pending.isEmpty else {
            return DevCacheScanReport(items: [], protectedJetBrainsConfigs: protectedNotes)
        }

        var slots = Array<DevCacheItem?>(repeating: nil, count: pending.count)
        let slotsLock = NSLock()

        SystemResourceThrottle.parallelForEach(count: pending.count) { idx in
            let cand = pending[idx]
            let bytes = SafetyGuard.calculateSizeBytes(at: cand.url)
            guard bytes > 0 else { return }
            let modDate = (try? cand.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            let item = DevCacheItem(
                id: cand.stdPath,
                title: cand.title,
                subtitle: cand.subtitle,
                ecosystem: cand.ecosystem,
                safetyTier: cand.tier,
                url: cand.url,
                sizeBytes: bytes,
                lastModified: modDate,
                isHostToolRunning: cand.isRunning,
                isSelected: cand.selected
            )
            slotsLock.lock()
            slots[idx] = item
            slotsLock.unlock()
        }

        let sorted = slots.compactMap { $0 }.sorted { lhs, rhs in
            if lhs.safetyTier != rhs.safetyTier {
                return lhs.safetyTier < rhs.safetyTier
            }
            return lhs.sizeBytes > rhs.sizeBytes
        }

        return DevCacheScanReport(items: sorted, protectedJetBrainsConfigs: protectedNotes)
    }

    // MARK: - JetBrains 多版本对比与最新版保护逻辑

    private static func scanJetBrainsDirectories(
        home: String,
        runningBundleIDs: Set<String>,
        appendItem: (URL, String, String, DevCacheEcosystem, DevCacheSafetyTier, Bool, Bool?) -> Void,
        protectedNotes: inout [String]
    ) {
        let fm = FileManager.default
        let jbCachesRoot = URL(fileURLWithPath: "\(home)/Library/Caches/JetBrains")
        let jbLogsRoot = URL(fileURLWithPath: "\(home)/Library/Logs/JetBrains")
        let jbSupportRoot = URL(fileURLWithPath: "\(home)/Library/Application Support/JetBrains")

        enum JBFolderKind {
            case caches
            case logs
            case appSupport
        }

        struct DiscoveredJBEntry {
            let url: URL
            let kind: JBFolderKind
            let parsed: JetBrainsVersionedDir
        }

        var discovered: [DiscoveredJBEntry] = []
        var maxVersionByProduct: [String: (versionString: String, parts: [Int])] = [:]

        func updateMaxVersion(productKey: String, versionString: String, parts: [Int]) {
            if let existing = maxVersionByProduct[productKey] {
                if compareVersions(existing.parts, parts) == .orderedAscending {
                    maxVersionByProduct[productKey] = (versionString, parts)
                }
            } else {
                maxVersionByProduct[productKey] = (versionString, parts)
            }
        }

        // 极速轻量读取已安装 JetBrains IDE 的 Info.plist 版本号（耗时 < 2ms，不扫描任何 .app 包大小）
        let installedBundles = AppScanner.quickInstalledBundleVersions()
        for appInfo in installedBundles {
            let bundleLower = appInfo.bundleIdentifier.lowercased()
            for prod in jetBrainsProducts where bundleLower == prod.bundleIDHint.lowercased() || bundleLower.hasPrefix(prod.bundleIDHint.lowercased() + ".") {
                let cleanVer = appInfo.version.prefix { $0.isNumber || $0 == "." }
                let parts = cleanVer.split(separator: ".").compactMap { Int($0) }
                if !parts.isEmpty {
                    let majorMinor = Array(parts.prefix(2))
                    let majorMinorStr = majorMinor.map(String.init).joined(separator: ".")
                    updateMaxVersion(productKey: prod.key, versionString: majorMinorStr, parts: majorMinor)
                }
            }
        }

        let roots: [(URL, JBFolderKind)] = [
            (jbCachesRoot, .caches),
            (jbLogsRoot, .logs),
            (jbSupportRoot, .appSupport)
        ]

        for (rootURL, kind) in roots {
            guard let children = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for childURL in children {
                let dirName = childURL.lastPathComponent
                if let parsed = parseJetBrainsDirectoryName(dirName) {
                    discovered.append(DiscoveredJBEntry(url: childURL, kind: kind, parsed: parsed))
                    updateMaxVersion(
                        productKey: parsed.productKey,
                        versionString: parsed.versionString,
                        parts: parsed.versionParts
                    )
                }
            }
        }

        func isProductRunning(_ productKey: String) -> Bool {
            guard let prod = jetBrainsProducts.first(where: { $0.key == productKey }) else { return false }
            let targetPrefix = prod.bundleIDHint.lowercased()
            return runningBundleIDs.contains { $0 == targetPrefix || $0.hasPrefix(targetPrefix + ".") }
        }

        for entry in discovered {
            let pKey = entry.parsed.productKey
            guard let maxVer = maxVersionByProduct[pKey] else { continue }
            let cmp = compareVersions(entry.parsed.versionParts, maxVer.parts)
            let isHistorical = (cmp == .orderedAscending)
            let running = isProductRunning(pKey)
            let prodTitle = "\(entry.parsed.displayName) \(entry.parsed.versionString)"

            if isHistorical {
                switch entry.kind {
                case .caches:
                    appendItem(
                        entry.url,
                        "\(prodTitle) · 历史旧版本索引与编译缓存",
                        "检测到本机已有更新版本 \(maxVer.versionString)，该旧版本残留缓存可 100% 安全清理",
                        .jetbrains,
                        .safeReclaim,
                        false,
                        true
                    )
                case .logs:
                    appendItem(
                        entry.url,
                        "\(prodTitle) · 历史旧版本诊断日志",
                        "检测到本机已有更新版本 \(maxVer.versionString)，该旧版本日志可安全清理",
                        .jetbrains,
                        .safeReclaim,
                        false,
                        true
                    )
                case .appSupport:
                    appendItem(
                        entry.url,
                        "\(prodTitle) · 历史旧版本插件与配置目录",
                        "本机最新为 \(maxVer.versionString)；默认不勾选，确认新版本已继承设置与插件后可勾选释放空间",
                        .jetbrains,
                        .legacySupportConfig,
                        false,
                        false
                    )
                }
            } else {
                switch entry.kind {
                case .appSupport:
                    protectedNotes.append("\(prodTitle) (\(entry.url.path))")
                case .caches:
                    appendItem(
                        entry.url,
                        "\(prodTitle) · 当前活跃版本索引缓存",
                        running
                            ? "检测到 \(entry.parsed.displayName) 正在运行！默认不勾选，仅在关闭 IDE 且需重建索引时清理"
                            : "当前最高版本缓存，默认不勾选；清理不会丢失配置与代码，但下次打开 IDE 需重新建立索引",
                        .jetbrains,
                        .currentVersionIndex,
                        running,
                        false
                    )
                case .logs:
                    appendItem(
                        entry.url,
                        "\(prodTitle) · 当前版本运行与崩溃日志",
                        running
                            ? "IDE 正在运行中，建议关闭后再清理日志"
                            : "清理历史 threadDumps 与 idea.log 日志，不影响任何 IDE 配置",
                        .jetbrains,
                        .safeReclaim,
                        running,
                        !running
                    )
                }
            }
        }

        let toolboxDownloadURL = jbSupportRoot.appendingPathComponent("Toolbox/download")
        appendItem(
            toolboxDownloadURL,
            "JetBrains Toolbox 历史安装包下载缓存",
            "Toolbox 完成 IDE 升级后遗留的旧安装包文件，清理不影响已安装的 IDE",
            .jetbrains,
            .safeReclaim,
            false,
            true
        )
    }
}
