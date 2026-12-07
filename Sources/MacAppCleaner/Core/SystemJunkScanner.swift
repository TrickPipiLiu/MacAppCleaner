import Foundation
import AppKit

/// 日常系统与应用垃圾扫描引擎：覆盖非开发类第三方应用缓存、沙盒内部纯缓存、崩溃转储日志、历史窗口状态与下载目录残留安装包
/// 铁律：严禁触碰 Application Support、Cookies、沙盒 Data/Documents（保护登录态与微信/办公聊天记录），且与开发者专属缓存模块自动去重
enum SystemJunkScanner {

    /// 已由「开发者缓存」模块精细化接管的目录名（小写），在本模块自动跳过防止跨模块重复列出
    private static let devModuleOwnedCacheNames: Set<String> = [
        "jetbrains",
        "org.swift.swiftpm",
        "cocoapods",
        "homebrew",
        "com.apple.dt.xcode",
        "yarn",
        "pnpm",
        "pip",
        "go-build"
    ]

    /// macOS 系统级核心服务缓存目录名（小写），保持豁免不动
    private static let systemReservedCacheNames: Set<String> = [
        "cloudkit",
        "geoservices",
        "familycircle",
        "passkit",
        "audio",
        "com.apple.helpd",
        "skywalk"
    ]

    /// 需要向下展开一层子目录的共享大厂父文件夹（避免一锅端整个厂商目录）
    private static let expandableVendorCacheFolders: Set<String> = [
        "google",
        "microsoft",
        "mozilla",
        "bravesoftware"
    ]

    private struct PendingJunkSpec {
        let stdURL: URL
        let title: String
        let subtitle: String
        let kind: SystemJunkKind
        let tier: SystemJunkSafetyTier
        let minBytes: Int64
    }

    static func scanAllSystemJunk(
        homeDir: String = NSHomeDirectory(),
        includeSystemDiagnosticReports: Bool = true,
        runningBundleIDs: Set<String>,
        runningAppNames: Set<String>,
        minimumCacheBytes: Int64 = 64 * 1024,
        ignoreManager: UserIgnoreListManager = .shared
    ) -> [SystemJunkItem] {
        var pendingSpecs: [PendingJunkSpec] = []
        var seenPaths = Set<String>()
        let fm = FileManager.default

        func appendCandidate(
            url: URL,
            title: String,
            subtitle: String,
            kind: SystemJunkKind,
            tier: SystemJunkSafetyTier,
            minBytes: Int64
        ) {
            let std = url.standardizedFileURL
            guard !seenPaths.contains(std.path) else { return }
            guard !ignoreManager.isIgnored(url: std) else { return }
            guard fm.fileExists(atPath: std.path) else { return }
            guard SafetyGuard.rejectionReason(for: std, homeDir: homeDir) == nil else { return }
            seenPaths.insert(std.path)
            pendingSpecs.append(
                PendingJunkSpec(
                    stdURL: std,
                    title: title,
                    subtitle: subtitle,
                    kind: kind,
                    tier: tier,
                    minBytes: minBytes
                )
            )
        }

        // 1. 扫描 ~/Library/Caches 下的第三方应用运行缓存（不含 Application Support，不退登录不丢书签）
        scanUserApplicationCaches(
            homeDir: homeDir,
            runningBundleIDs: runningBundleIDs,
            runningAppNames: runningAppNames,
            minimumBytes: minimumCacheBytes,
            append: appendCandidate
        )

        // 2. 扫描 ~/Library/Containers/<BundleID>/Data/Library/Caches 沙盒应用内部纯缓存（严禁触碰 Data/Documents 与 Application Support！）
        scanSandboxedApplicationCaches(
            homeDir: homeDir,
            runningBundleIDs: runningBundleIDs,
            minimumBytes: minimumCacheBytes,
            append: appendCandidate
        )

        // 3. 扫描崩溃转储 (DiagnosticReports) 与第三方应用运行日志 (~/Library/Logs)
        scanDiagnosticAndAppLogs(
            homeDir: homeDir,
            includeSystemDiagnosticReports: includeSystemDiagnosticReports,
            minimumBytes: max(1024, minimumCacheBytes / 2),
            append: appendCandidate
        )

        // 4. 扫描已退出第三方应用的历史窗口恢复状态 (~/Library/Saved Application State/*.savedState)
        scanSavedApplicationStates(
            homeDir: homeDir,
            runningBundleIDs: runningBundleIDs,
            minimumBytes: max(1024, minimumCacheBytes / 2),
            append: appendCandidate
        )

        // 5. 扫描 ~/Downloads 顶层遗留的 .dmg / .pkg 安装包（默认不勾选，供用户核对回收）
        scanDownloadedInstallers(
            homeDir: homeDir,
            minimumBytes: minimumCacheBytes,
            append: appendCandidate
        )

        guard !pendingSpecs.isEmpty else { return [] }

        var slots = Array<SystemJunkItem?>(repeating: nil, count: pendingSpecs.count)
        let slotsLock = NSLock()

        SystemResourceThrottle.parallelForEach(count: pendingSpecs.count) { idx in
            let spec = pendingSpecs[idx]
            let bytes = SafetyGuard.calculateSizeBytes(at: spec.stdURL)
            guard bytes >= spec.minBytes else { return }

            let modDate = (try? spec.stdURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            let needsAdmin = SafetyGuard.requiresAdminToModify(spec.stdURL)
            let item = SystemJunkItem(
                id: spec.stdURL.path,
                title: spec.title,
                subtitle: spec.subtitle,
                kind: spec.kind,
                safetyTier: spec.tier,
                url: spec.stdURL,
                sizeBytes: bytes,
                lastModified: modDate,
                requiresAdmin: needsAdmin,
                isSelected: spec.tier == .safeAutoReclaim && !needsAdmin
            )
            slotsLock.lock()
            slots[idx] = item
            slotsLock.unlock()
        }

        return slots.compactMap { $0 }.sorted { lhs, rhs in
            if lhs.safetyTier != rhs.safetyTier {
                return lhs.safetyTier < rhs.safetyTier
            }
            return lhs.sizeBytes > rhs.sizeBytes
        }
    }

    // MARK: - 1. 标准第三方应用缓存 (~/Library/Caches)

    private static func scanUserApplicationCaches(
        homeDir: String,
        runningBundleIDs: Set<String>,
        runningAppNames: Set<String>,
        minimumBytes: Int64,
        append: (URL, String, String, SystemJunkKind, SystemJunkSafetyTier, Int64) -> Void
    ) {
        let cachesRoot = URL(fileURLWithPath: "\(homeDir)/Library/Caches")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: cachesRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for entry in entries {
            if isSymbolicLink(entry) { continue }
            let name = entry.lastPathComponent
            let lower = name.lowercased()

            if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.hasPrefix("systemgroup.com.apple.") {
                continue
            }
            if devModuleOwnedCacheNames.contains(lower) || systemReservedCacheNames.contains(lower) {
                continue
            }
            if lower.contains("macappcleaner") {
                continue
            }

            if expandableVendorCacheFolders.contains(lower) {
                guard let subEntries = try? FileManager.default.contentsOfDirectory(
                    at: entry,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for sub in subEntries where !isSymbolicLink(sub) {
                    let subName = sub.lastPathComponent
                    let combinedLabel = "\(name) · \(subName)"
                    let isRunning = matchesRunningHost(identifierOrName: subName, vendorHint: name, runningBundleIDs: runningBundleIDs, runningAppNames: runningAppNames)
                    let tier: SystemJunkSafetyTier = isRunning ? .activeAppDefer : .safeAutoReclaim
                    let desc = isRunning
                        ? "宿主程序正在运行 · 清理仅涉网页/媒体离线缓存（不退登录、不丢书签），建议退出后再勾"
                        : "纯离线媒体与渲染缓存 · 不触碰 Application Support 账号密码与书签数据"
                    append(sub, "\(combinedLabel) 运行缓存", desc, .appRuntimeCaches, tier, minimumBytes)
                }
                continue
            }

            if SafetyGuard.isUnsafeGenericOrVendorName(name) {
                continue
            }

            let isRunning = matchesRunningHost(identifierOrName: name, vendorHint: nil, runningBundleIDs: runningBundleIDs, runningAppNames: runningAppNames)
            let tier: SystemJunkSafetyTier = isRunning ? .activeAppDefer : .safeAutoReclaim
            let friendly = readableIdentifierTitle(name)
            let desc = isRunning
                ? "检测到应用正在运行 · 建议先退出应用再清理缓存以防瞬时写入冲突"
                : "纯应用运行临时缓存（~/Library/Caches）· 保留全部个人配置与登录状态"
            append(entry, "\(friendly) 缓存", desc, .appRuntimeCaches, tier, minimumBytes)
        }
    }

    // MARK: - 2. 沙盒应用内部纯缓存 (~/Library/Containers/<BundleID>/Data/Library/Caches)

    private static func scanSandboxedApplicationCaches(
        homeDir: String,
        runningBundleIDs: Set<String>,
        minimumBytes: Int64,
        append: (URL, String, String, SystemJunkKind, SystemJunkSafetyTier, Int64) -> Void
    ) {
        let containersRoot = URL(fileURLWithPath: "\(homeDir)/Library/Containers")
        guard let containers = try? FileManager.default.contentsOfDirectory(
            at: containersRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for container in containers {
            if isSymbolicLink(container) { continue }
            let bundleID = container.lastPathComponent
            let lower = bundleID.lowercased()

            if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.hasPrefix("com.docker.") {
                continue
            }

            let sandboxCachesURL = container.appendingPathComponent("Data/Library/Caches")
            if !FileManager.default.fileExists(atPath: sandboxCachesURL.path) || isSymbolicLink(sandboxCachesURL) {
                continue
            }

            let isRunning = runningBundleIDs.contains(lower)
            let tier: SystemJunkSafetyTier = isRunning ? .activeAppDefer : .safeAutoReclaim
            let friendly = readableIdentifierTitle(bundleID)
            let desc = isRunning
                ? "沙盒应用运行中 · 仅定位 Data/Library/Caches 纯缓存（100% 隔离保护聊天记录与本地文稿）"
                : "沙盒内部临时缓存 · 严守边界不触碰 Data/Documents 与聊天账本数据库"
            append(sandboxCachesURL, "\(friendly) 沙盒缓存", desc, .sandboxContainerCaches, tier, minimumBytes)
        }
    }

    // MARK: - 3. 崩溃转储与应用运行日志 (DiagnosticReports & ~/Library/Logs)

    private static func scanDiagnosticAndAppLogs(
        homeDir: String,
        includeSystemDiagnosticReports: Bool,
        minimumBytes: Int64,
        append: (URL, String, String, SystemJunkKind, SystemJunkSafetyTier, Int64) -> Void
    ) {
        let userDiagRoot = URL(fileURLWithPath: "\(homeDir)/Library/Logs/DiagnosticReports")
        if let diagItems = try? FileManager.default.contentsOfDirectory(at: userDiagRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let validDiagExtensions: Set<String> = ["ips", "crash", "hang", "spin", "diag", "panic"]
            for fileURL in diagItems where !isSymbolicLink(fileURL) {
                let lowerName = fileURL.lastPathComponent.lowercased()
                if lowerName.hasPrefix("com.apple.") { continue }
                let ext = fileURL.pathExtension.lowercased()
                guard validDiagExtensions.contains(ext) else { continue }
                append(
                    fileURL,
                    "崩溃诊断转储 · \(fileURL.lastPathComponent)",
                    "历史程序崩溃/卡死诊断快照（~/Library/Logs/DiagnosticReports），清理不影响任何软件运行",
                    .crashAndDiagnosticLogs,
                    .safeAutoReclaim,
                    1024
                )
            }
        }

        if includeSystemDiagnosticReports {
            let sysDiagRoot = URL(fileURLWithPath: "/Library/Logs/DiagnosticReports")
            if let sysDiagItems = try? FileManager.default.contentsOfDirectory(at: sysDiagRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                let validDiagExtensions: Set<String> = ["ips", "crash", "hang", "spin", "diag"]
                for fileURL in sysDiagItems where !isSymbolicLink(fileURL) {
                    let lowerName = fileURL.lastPathComponent.lowercased()
                    if lowerName.hasPrefix("com.apple.") || lowerName.hasPrefix("kernel") { continue }
                    let ext = fileURL.pathExtension.lowercased()
                    guard validDiagExtensions.contains(ext) else { continue }
                    append(
                        fileURL,
                        "系统级崩溃报告 · \(fileURL.lastPathComponent)",
                        "历史崩溃诊断文件（/Library/Logs/DiagnosticReports）",
                        .crashAndDiagnosticLogs,
                        .safeAutoReclaim,
                        4096
                    )
                }
            }
        }

        let userLogsRoot = URL(fileURLWithPath: "\(homeDir)/Library/Logs")
        if let logEntries = try? FileManager.default.contentsOfDirectory(at: userLogsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for entry in logEntries where !isSymbolicLink(entry) {
                let name = entry.lastPathComponent
                let lower = name.lowercased()
                if lower == "diagnosticreports" || lower.hasPrefix("com.apple.") || devModuleOwnedCacheNames.contains(lower) {
                    continue
                }
                if SafetyGuard.isUnsafeGenericOrVendorName(name) && !expandableVendorCacheFolders.contains(lower) {
                    continue
                }
                if expandableVendorCacheFolders.contains(lower) {
                    if let subLogs = try? FileManager.default.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for sub in subLogs where !isSymbolicLink(sub) {
                            append(
                                sub,
                                "\(name) · \(sub.lastPathComponent) 运行日志",
                                "第三方应用日常输出日志（~/Library/Logs），可随时安全回收",
                                .crashAndDiagnosticLogs,
                                .safeAutoReclaim,
                                minimumBytes
                            )
                        }
                    }
                    continue
                }

                append(
                    entry,
                    "\(readableIdentifierTitle(name)) 运行日志",
                    "第三方应用历史运行日志（~/Library/Logs），不影响软件配置与数据",
                    .crashAndDiagnosticLogs,
                    .safeAutoReclaim,
                    minimumBytes
                )
            }
        }
    }

    // MARK: - 4. 已退出应用窗口恢复状态 (~/Library/Saved Application State)

    private static func scanSavedApplicationStates(
        homeDir: String,
        runningBundleIDs: Set<String>,
        minimumBytes: Int64,
        append: (URL, String, String, SystemJunkKind, SystemJunkSafetyTier, Int64) -> Void
    ) {
        let savedStateRoot = URL(fileURLWithPath: "\(homeDir)/Library/Saved Application State")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: savedStateRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        for entry in entries where !isSymbolicLink(entry) {
            let name = entry.lastPathComponent
            let lower = name.lowercased()
            guard lower.hasSuffix(".savedstate") else { continue }
            if lower.hasPrefix("com.apple.") { continue }

            let bundleID = String(name.dropLast(".savedState".count))
            if bundleID.lowercased().contains("macappcleaner") { continue }

            let isRunning = runningBundleIDs.contains(bundleID.lowercased())
            if isRunning { continue }

            append(
                entry,
                "\(readableIdentifierTitle(bundleID)) 历史窗口快照",
                "已退出应用的旧窗口位置与恢复快照缓存（.savedState）",
                .savedWindowStates,
                .safeAutoReclaim,
                minimumBytes
            )
        }
    }

    // MARK: - 5. 下载目录顶层残留安装包 (~/Downloads/*.dmg, *.pkg)

    private static func scanDownloadedInstallers(
        homeDir: String,
        minimumBytes: Int64,
        append: (URL, String, String, SystemJunkKind, SystemJunkSafetyTier, Int64) -> Void
    ) {
        let downloadsRoot = URL(fileURLWithPath: "\(homeDir)/Downloads")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: downloadsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let now = Date()
        for entry in entries {
            if isSymbolicLink(entry) { continue }
            let ext = entry.pathExtension.lowercased()
            guard ext == "dmg" || ext == "pkg" else { continue }

            let modDate = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            let ageHint: String
            if let mod = modDate {
                let days = max(0, Int(now.timeIntervalSince(mod) / 86400))
                ageHint = days == 0 ? "今日下载" : "留存于 \(days) 天前"
            } else {
                ageHint = "下载目录安装包"
            }

            append(
                entry,
                entry.lastPathComponent,
                "\(ageHint) · 默认不勾选，若对应软件已安装至 Applications 可勾选移入废纸篓释放空间",
                .downloadedInstallers,
                .manualConfirmInstaller,
                minimumBytes
            )
        }
    }

    // MARK: - 辅助工具

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
    }

    private static func matchesRunningHost(
        identifierOrName: String,
        vendorHint: String?,
        runningBundleIDs: Set<String>,
        runningAppNames: Set<String>
    ) -> Bool {
        let lower = identifierOrName.lowercased()
        if runningBundleIDs.contains(lower) {
            return true
        }
        if runningAppNames.contains(lower) {
            return true
        }
        if let vendor = vendorHint?.lowercased() {
            let combined = "\(vendor) \(lower)"
            if runningAppNames.contains(combined) {
                return true
            }
        }
        return runningBundleIDs.contains { $0.hasSuffix("." + lower) }
    }

    private static func readableIdentifierTitle(_ raw: String) -> String {
        let parts = raw.split(separator: ".").map(String.init)
        if parts.count >= 3, let tail = parts.last, tail.count >= 2 {
            let vendor = parts[parts.count - 2]
            if vendor.lowercased() != "com" && vendor.lowercased() != "org" && vendor.lowercased() != "io" {
                return "\(tail) (\(raw))"
            }
        }
        return raw
    }
}
