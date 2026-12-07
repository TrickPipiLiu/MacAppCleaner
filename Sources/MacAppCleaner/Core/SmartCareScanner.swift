import Foundation
import AppKit

/// 一键安全体检五大纯安全清理域（严格排除任何个人文档、聊天记录、账号偏好设置与下载安装包）
enum SmartCareBucketKind: String, CaseIterable, Identifiable {
    case dailyAppCaches = "日常应用与沙盒纯缓存"
    case crashAndLogs = "历史崩溃报告与运行日志"
    case devSafeCaches = "开发工具与包管理离线缓存"
    case aiRedundantCaches = "AI 编辑器旧版插件与碎片"
    case orphanSafeRemnants = "已卸载软件无主缓存与失效自启"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dailyAppCaches:     return "wand.and.stars"
        case .crashAndLogs:       return "doc.text.magnifyingglass"
        case .devSafeCaches:      return "shippingbox.fill"
        case .aiRedundantCaches:  return "puzzlepiece.extension.fill"
        case .orphanSafeRemnants: return "sparkles.rectangle.stack.fill"
        }
    }

    var noviceSafetyPromise: String {
        switch self {
        case .dailyAppCaches:
            return "仅清理已关闭软件的临时加速缓存，100% 保留登录状态、书签与微信/办公聊天记录"
        case .crashAndLogs:
            return "历史报错诊断转储 (.ips / .log)，清理对日常使用没有任何副作用"
        case .devSafeCaches:
            return "已完成安装的包管理压缩包与旧版 IDE 缓存，不影响任何已装环境与源码"
        case .aiRedundantCaches:
            return "升级后残留的旧版本插件与模型拉取中断碎片，自动保护当前最新版插件与完整模型"
        case .orphanSafeRemnants:
            return "已卸载软件遗留的无主纯缓存与失效启动项，不触碰任何疑似存档目录"
        }
    }

    var targetDetailSection: SidebarSection {
        switch self {
        case .dailyAppCaches, .crashAndLogs:
            return .systemJunk
        case .devSafeCaches, .aiRedundantCaches:
            return .developerCaches
        case .orphanSafeRemnants:
            return .orphans
        }
    }
}

/// 单个安全体检分类桶结果
struct SmartCareBucket: Identifiable {
    let kind: SmartCareBucketKind
    var items: [LeftoverItem]
    var isSelected: Bool

    var id: String { kind.id }

    var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    var itemCount: Int {
        items.count
    }
}

/// 一键安全体检完整综合报告
struct SmartCareReport {
    let scannedAt: Date
    let durationMilliseconds: Int
    var buckets: [SmartCareBucket]
    /// 下载目录中发现的 .dmg / .pkg 安装包提示（仅作只读引导提示，绝不纳入一键自动清理！）
    let optionalInstallerCount: Int
    let optionalInstallerBytes: Int64

    var totalFoundBytes: Int64 {
        buckets.reduce(0) { $0 + $1.totalBytes }
    }

    var totalFoundCount: Int {
        buckets.reduce(0) { $0 + $1.itemCount }
    }

    var selectedBytes: Int64 {
        buckets.filter(\.isSelected).reduce(0) { $0 + $1.totalBytes }
    }

    var selectedItems: [LeftoverItem] {
        buckets.filter(\.isSelected).flatMap(\.items)
    }

    var selectedItemCount: Int {
        buckets.filter(\.isSelected).reduce(0) { $0 + $1.itemCount }
    }
}

/// 一键安全体检聚合引擎：多核并发扫描全盘 100% 纯安全可回收项，跨模块严格去重且零触碰用户数据与需提权目录
enum SmartCareScanner {

    /// 执行全盘有界并发纯安全体检（启用磁盘 I/O 礼让 + 协作取消，避免嵌套全核并发拖慢其他运行中软件）
    static func runScan(
        homeDir: String = NSHomeDirectory(),
        runningBundleIDs: Set<String>,
        runningAppNames: Set<String>,
        includeGlobalDevAndOrphans: Bool = true,
        ignoreManager: UserIgnoreListManager = .shared,
        shouldCancel: (() -> Bool)? = nil
    ) -> SmartCareReport {
        let start = DispatchTime.now()

        if shouldCancel?() == true {
            return SmartCareReport(
                scannedAt: Date(),
                durationMilliseconds: 1,
                buckets: [],
                optionalInstallerCount: 0,
                optionalInstallerBytes: 0
            )
        }

        var sysJunkResults: [SystemJunkItem] = []
        var devCacheResults: [DevCacheItem] = []
        var aiSnapshot: AIEditorAndModelSnapshot? = nil
        var orphanGroups: [OrphanGroup] = []
        let resultLock = NSLock()

        let taskCount = includeGlobalDevAndOrphans ? 4 : 2
        // 限制外层并发为 2（内部子扫描器本身已有有界并发），彻底杜绝 4 × N 线程超订阅与磁盘队列饱和
        SystemResourceThrottle.parallelForEach(count: taskCount, maxConcurrency: 2, throttleDiskIO: true) { taskIdx in
            if shouldCancel?() == true { return }
            switch taskIdx {
            case 0:
                let junk = SystemJunkScanner.scanAllSystemJunk(
                    homeDir: homeDir,
                    includeSystemDiagnosticReports: includeGlobalDevAndOrphans,
                    runningBundleIDs: runningBundleIDs,
                    runningAppNames: runningAppNames,
                    ignoreManager: ignoreManager
                )
                resultLock.lock()
                sysJunkResults = junk
                resultLock.unlock()
            case 1:
                let ai = AIEditorAndModelScanner.scanAll(
                    homeDir: homeDir,
                    runningBundleIDs: runningBundleIDs,
                    ignoreManager: ignoreManager
                )
                resultLock.lock()
                aiSnapshot = ai
                resultLock.unlock()
            case 2:
                let dev = DevCacheScanner.scanAllDeveloperCaches(
                    runningBundleIDs: runningBundleIDs,
                    ignoreManager: ignoreManager
                ).items
                resultLock.lock()
                devCacheResults = dev
                resultLock.unlock()
            case 3:
                let orphans = OrphanScanner.scanOrphans(ignoreManager: ignoreManager)
                resultLock.lock()
                orphanGroups = orphans
                resultLock.unlock()
            default:
                break
            }
        }

        if shouldCancel?() == true {
            return SmartCareReport(
                scannedAt: Date(),
                durationMilliseconds: max(1, Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)),
                buckets: [],
                optionalInstallerCount: 0,
                optionalInstallerBytes: 0
            )
        }

        // 严格跨扫描器物理路径去重：防止同一缓存目录在不同分类桶被重复统计或重复移入废纸篓
        var seenCanonicalPaths = Set<String>()

        func admitSafeItem(
            url: URL,
            category: LeftoverCategory,
            reason: String,
            bytes: Int64
        ) -> LeftoverItem? {
            guard bytes > 0 else { return nil }
            guard !ignoreManager.isIgnored(url: url) else { return nil }
            guard SafetyGuard.rejectionReason(for: url, homeDir: homeDir) == nil else { return nil }
            guard !SafetyGuard.requiresAdminToModify(url) else { return nil }

            let canonical = url.resolvingSymlinksInPath().path
            // 额外兜底防重叠：若某父目录或子目录已被收录，跳过避免嵌套重复统计
            for existing in seenCanonicalPaths {
                if canonical == existing
                    || canonical.hasPrefix(existing + "/")
                    || existing.hasPrefix(canonical + "/") {
                    return nil
                }
            }
            seenCanonicalPaths.insert(canonical)

            return LeftoverItem(
                id: url.standardizedFileURL.path,
                url: url,
                category: category,
                confidence: .exact,
                matchReason: reason,
                sizeBytes: bytes,
                requiresAdmin: false,
                isSelected: true
            )
        }

        // 桶 3：开发者与包管理离线纯缓存（优先登记具体工具缓存，避免与通用缓存重叠）
        var devItems: [LeftoverItem] = []
        for dev in devCacheResults where dev.safetyTier == .safeReclaim && !dev.isHostToolRunning {
            if let item = admitSafeItem(
                url: dev.url,
                category: .developerCache,
                reason: "\(dev.ecosystem.rawValue) · \(dev.title)",
                bytes: dev.sizeBytes
            ) {
                devItems.append(item)
            }
        }

        // 桶 4：AI 编辑器多版本旧插件与中断下载模型碎片（绝不含完整已装大模型！）
        var aiItems: [LeftoverItem] = []
        if let snap = aiSnapshot {
            for ext in snap.editorItems where !ext.isEditorRunning {
                if let item = admitSafeItem(
                    url: ext.url,
                    category: .aiExtensionAndCache,
                    reason: ext.title,
                    bytes: ext.sizeBytes
                ) {
                    aiItems.append(item)
                }
            }
            for orphanBlob in snap.modelEntries where orphanBlob.isOrphanPartialBlob {
                if let item = admitSafeItem(
                    url: orphanBlob.primaryURL,
                    category: .localAIModel,
                    reason: orphanBlob.modelName,
                    bytes: orphanBlob.exclusiveBytes
                ) {
                    aiItems.append(item)
                }
            }
        }

        // 桶 1 & 桶 2：日常应用/沙盒纯缓存 + 崩溃与运行日志（统计下载目录安装包仅作提示，绝不自动勾入！）
        var dailyCacheItems: [LeftoverItem] = []
        var logItems: [LeftoverItem] = []
        var installerHintCount = 0
        var installerHintBytes: Int64 = 0

        for junk in sysJunkResults {
            if junk.kind == .downloadedInstallers {
                installerHintCount += 1
                installerHintBytes += junk.sizeBytes
                continue
            }
            guard junk.safetyTier == .safeAutoReclaim, !junk.requiresAdmin else {
                continue
            }

            switch junk.kind {
            case .appRuntimeCaches, .sandboxContainerCaches, .savedWindowStates:
                let cat: LeftoverCategory = (junk.kind == .savedWindowStates) ? .savedState : .systemJunkCache
                if let item = admitSafeItem(url: junk.url, category: cat, reason: junk.title, bytes: junk.sizeBytes) {
                    dailyCacheItems.append(item)
                }
            case .crashAndDiagnosticLogs:
                if let item = admitSafeItem(url: junk.url, category: .logsAndCrash, reason: junk.title, bytes: junk.sizeBytes) {
                    logItems.append(item)
                }
            case .downloadedInstallers:
                break
            }
        }

        // 桶 5：已卸载软件无主纯缓存与确凿失效的用户级 LaunchAgents（严格排除 Application Support / Containers / Preferences！）
        var orphanSafeItems: [LeftoverItem] = []
        for grp in orphanGroups {
            for item in grp.items where item.isSelected && !item.requiresAdmin {
                let allowedOrphanCats: Set<LeftoverCategory> = [
                    .caches, .savedState, .httpWebKit, .logsAndCrash, .launchAgents
                ]
                guard allowedOrphanCats.contains(item.category) else { continue }
                if let admitted = admitSafeItem(
                    url: item.url,
                    category: item.category,
                    reason: "\(grp.displayTitle) · \(item.matchReason)",
                    bytes: item.sizeBytes
                ) {
                    orphanSafeItems.append(admitted)
                }
            }
        }

        let orderedSpecs: [(SmartCareBucketKind, [LeftoverItem])] = [
            (.dailyAppCaches, dailyCacheItems),
            (.crashAndLogs, logItems),
            (.devSafeCaches, devItems),
            (.aiRedundantCaches, aiItems),
            (.orphanSafeRemnants, orphanSafeItems)
        ]

        let buckets: [SmartCareBucket] = orderedSpecs.map { kind, list in
            let sorted = list.sorted { $0.sizeBytes > $1.sizeBytes }
            return SmartCareBucket(
                kind: kind,
                items: sorted,
                isSelected: !sorted.isEmpty
            )
        }

        let elapsedMs = max(1, Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000))
        return SmartCareReport(
            scannedAt: Date(),
            durationMilliseconds: elapsedMs,
            buckets: buckets,
            optionalInstallerCount: installerHintCount,
            optionalInstallerBytes: installerHintBytes
        )
    }
}
