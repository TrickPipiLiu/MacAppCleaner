import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SidebarSection: String, CaseIterable, Identifiable {
    case smartCare = "一键安全体检"
    case uninstaller = "应用连根卸载"
    case universalThinning = "应用架构瘦身"
    case systemJunk = "日常垃圾清理"
    case spaceLens = "磁盘空间透视"
    case largeAndDuplicates = "大文件与重复去重"
    case developerCaches = "开发者缓存与项目瘦身"
    case orphans = "孤儿残留清理"
    case systemToolbox = "实用急救工具箱"
    case daemonsAndReceipts = "后台服务与收据"
    case trashMonitor = "废纸篓监听与自启"
    case safetyAudit = "安全边界自检"
    case history = "清理审计日志"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .smartCare: return "bolt.heart.fill"
        case .uninstaller: return "square.grid.2x2.fill"
        case .universalThinning: return "cpu.fill"
        case .systemJunk: return "wand.and.stars"
        case .spaceLens: return "chart.pie.fill"
        case .largeAndDuplicates: return "doc.on.doc.fill"
        case .developerCaches: return "wrench.and.screwdriver.fill"
        case .orphans: return "sparkles.rectangle.stack.fill"
        case .systemToolbox: return "cross.case.fill"
        case .daemonsAndReceipts: return "gearshape.2.fill"
        case .trashMonitor: return "trash.circle.fill"
        case .safetyAudit: return "checkmark.shield.fill"
        case .history: return "clock.arrow.circlepath"
        }
    }

    var subtitle: String {
        switch self {
        case .smartCare: return "纯安全缓存一键总览 · 零风险"
        case .uninstaller: return "按本体 + 残留总体积排序"
        case .universalThinning: return "剥离跨芯片冗余指令 · 支持还原"
        case .systemJunk: return "应用缓存 · 崩溃日志 · 残留安装包"
        case .spaceLens: return "交互式占比雷达 · 逐层下钻"
        case .largeAndDuplicates: return "冷门大文件 · SHA-256 精确去重"
        case .developerCaches: return "包缓存 · 工程 · AI 插件与大模型"
        case .orphans: return "清理已删软件遗留垃圾"
        case .systemToolbox: return "释放本地快照 · 无损急救修复"
        case .daemonsAndReceipts: return "LaunchDaemons 与 .pkg"
        case .trashMonitor: return "菜单栏容量与内存盘 · 自启守护"
        case .safetyAudit: return "双向白名单与越界干跑测试"
        case .history: return "全部移入废纸篓可回溯"
        }
    }
}

struct CustomAuditProbeOutcome {
    let isBlocked: Bool
    let detail: String
}

enum ServiceFilterMode: String, CaseIterable, Identifiable {
    case all = "全部第三方项"
    case orphanOnly = "仅孤儿/失效项"
    case daemons = "系统守护 (Daemons)"
    case agents = "登录代理 (Agents)"
    case helpers = "特权助手 (Helpers)"
    case receipts = "安装收据 (.pkg)"

    var id: String { rawValue }
}

struct StatusBanner: Identifiable {
    let id = UUID()
    let isWarning: Bool
    let title: String
    let detail: String
}

struct PendingHighRiskRestoreRequest: Identifiable {
    let id = UUID()
    let recordID: UUID
    let entries: [CleanupRecord.TrashedEntry]
    let label: String
    let highRiskPaths: [String]
}

/// 跨线程协作取消令牌，供大文件/重复文件后台扫描随时中止磁盘枚举与 SHA-256 哈希 I/O
private final class LargeDupCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

@MainActor
final class AppViewModel: ObservableObject {

    static weak var shared: AppViewModel?

    private static let savedLargeDupRootsKey = "MacAppCleaner.SavedLargeDuplicateScanRoots"

    @Published var selectedSection: SidebarSection = .smartCare
    @Published var isDropTargetHighlighted: Bool = false

    // 个人永久忽略白名单状态
    @Published private(set) var ignoredEntries: [IgnoredEntry] = []
    @Published private(set) var ignoredAppsCount: Int = 0
    @Published var showClearIgnoredListConfirm: Bool = false

    // 模块 0：一键安全体检首页总览（Smart Care）
    @Published var smartCareReport: SmartCareReport? = nil
    @Published var isScanningSmartCare: Bool = false
    @Published var hasScannedSmartCareOnce: Bool = false
    @Published var showSmartCareConfirm: Bool = false
    @Published var lastSmartCareFreedBytes: Int64? = nil
    @Published var hasFullDiskAccess: Bool = false

    // 模块 1：已安装应用卸载 + 预缓存 O(1) 排序汇总结果 + 后台并发汇总「本体 + 关联残留」总体积
    @Published var installedApps: [InstalledApp] = [] {
        didSet { rebuildDisplayedApps(preserveCurrentOrder: suppressAppAutoResort) }
    }
    @Published private(set) var displayedApps: [InstalledApp] = []
    @Published private(set) var displayedCombinedBytes: Int64 = 0
    @Published private(set) var displayedLeftoverBytes: Int64 = 0
    @Published private(set) var displayedMaxAppBytes: Int64 = 1
    @Published private(set) var externalAppsCount: Int = 0
    @Published private(set) var appStoreAppsCount: Int = 0
    @Published private(set) var hasPendingAppOrderRefresh: Bool = false

    @Published var isScanningApps: Bool = false
    @Published var isCalculatingCombinedSizes: Bool = false
    @Published var combinedSizeCalculatedCount: Int = 0
    @Published var selectedAppID: String?
    @Published var currentAppLeftovers: [LeftoverItem] = []
    @Published var isScanningLeftovers: Bool = false
    @Published var appSearchQuery: String = "" {
        didSet {
            if oldValue != appSearchQuery {
                rebuildDisplayedApps()
            }
        }
    }
    @Published var appSourceFilter: AppSourceFilter = .all {
        didSet {
            if oldValue != appSourceFilter {
                rebuildDisplayedApps()
                if let curID = selectedAppID, !displayedApps.contains(where: { $0.id == curID }) {
                    if let first = displayedApps.first {
                        selectApp(first)
                    } else {
                        selectedAppID = nil
                        currentAppLeftovers = []
                    }
                } else if selectedAppID == nil, let first = displayedApps.first {
                    selectApp(first)
                }
            }
        }
    }
    @Published var appSortOrder: AppSortOrder = .combinedSizeDesc {
        didSet {
            if oldValue != appSortOrder {
                rebuildDisplayedApps()
            }
        }
    }

    private var suppressAppAutoResort: Bool = false
    private var cachedLeftoversByAppID: [String: [LeftoverItem]] = [:]
    private var sharedLeftoverSnapshot: LeftoverEnvironmentSnapshot?
    private var appScanGeneration = UUID()
    private var smartCareScanGen = UUID()
    private var smartCareCancelBox = LargeDupCancelBox()
    private var largeDupScanGen = UUID()
    private var largeDupCancelBox = LargeDupCancelBox()
    private var orphanScanGen = UUID()

    // 模块 1.5：日常系统与应用垃圾清理
    @Published var systemJunkItems: [SystemJunkItem] = []
    @Published var isScanningSystemJunk: Bool = false
    @Published var hasScannedSystemJunkOnce: Bool = false
    @Published var systemJunkKindFilter: SystemJunkKind? = nil
    @Published var systemJunkSearchQuery: String = ""

    // 模块 1.8：大文件雷达与 SHA-256 重复文件去重
    @Published var largeDupSubTab: LargeDuplicateSubTab = .largeFiles
    @Published var largeDupScanRoots: [URL] = []
    @Published var largeFileThreshold: LargeFileThreshold = .mb100
    @Published var largeFileItems: [LargeFileItem] = []
    @Published var duplicateGroups: [DuplicateFileGroup] = []
    @Published var isScanningLargeDup: Bool = false
    @Published var hasScannedLargeDupOnce: Bool = false
    @Published var largeFileCategoryFilter: LargeFileCategory? = nil
    @Published var largeDupSearchQuery: String = ""

    // 模块 3：孤儿残留清理
    @Published var orphanGroups: [OrphanGroup] = []
    @Published var isScanningOrphans: Bool = false
    @Published var hasScannedOrphansOnce: Bool = false
    @Published var orphanSearchQuery: String = ""

    // 模块 4：后台服务与 .pkg 收据
    @Published var serviceEntries: [SystemServiceEntry] = []
    @Published var isScanningServices: Bool = false
    @Published var hasScannedServicesOnce: Bool = false
    @Published var serviceFilter: ServiceFilterMode = .orphanOnly
    @Published var lockHealthyActiveServices: Bool = true {
        didSet {
            if lockHealthyActiveServices {
                var updated = serviceEntries
                for idx in updated.indices where !updated[idx].isOrphaned {
                    updated[idx].isSelected = false
                }
                serviceEntries = updated
            }
        }
    }
    @Published var serviceSearchQuery: String = ""

    // 模块 7：历史记录与全局确认弹窗状态
    @Published var historyRecords: [CleanupRecord] = []
    @Published var isExecutingCleanup: Bool = false
    @Published var isRestoringHistory: Bool = false
    @Published var showClearHistoryConfirm: Bool = false
    @Published var pendingHighRiskRestore: PendingHighRiskRestoreRequest? = nil
    @Published var statusBanner: StatusBanner?
    @Published var showAppUninstallConfirm: Bool = false
    @Published var showSystemJunkConfirm: Bool = false
    @Published var showLargeFilesConfirm: Bool = false
    @Published var showDuplicatesConfirm: Bool = false
    @Published var showOrphansConfirm: Bool = false
    @Published var showServicesConfirm: Bool = false
    @Published var isManualTrashScanning: Bool = false

    // 模块 1.3：通用二进制架构无损瘦身
    @Published var universalCandidates: [UniversalThinCandidateApp] = []
    @Published var universalSingleArchCount: Int = 0
    @Published var universalFilterMode: UniversalThinFilterMode = .all
    @Published var universalSearchQuery: String = ""
    @Published var backupBeforeUniversalThin: Bool = true
    @Published var isScanningUniversalApps: Bool = false
    @Published var hasScannedUniversalAppsOnce: Bool = false
    @Published var showUniversalThinConfirm: Bool = false

    // 独立领域 Store 与系统监控器（避免局部高频刷新扩散至无关页面）
    let spaceLensStore = SpaceLensStore()
    let devCleanerStore = DevCleanerStore()
    let toolboxStore = SystemToolboxStore()
    let trashWatcher = TrashWatcher()
    let diskMonitor = DiskSpaceMonitor()
    let memoryMonitor = MemoryPressureMonitor()
    let cpuMonitor = CPUUsageMonitor()

    init() {
        Self.shared = self
        refreshPermissionState()
        ignoredEntries = UserIgnoreListManager.shared.allEntries()
        historyRecords = CleanerService.loadHistory()
        loadInitialLargeDupScanRoots()
        spaceLensStore.onStatusBanner = { [weak self] banner in
            self?.statusBanner = banner
        }
        spaceLensStore.onCleanupExecutingChanged = { [weak self] busy in
            self?.isExecutingCleanup = busy
        }
        spaceLensStore.onCleanupCompleted = { [weak self] outcome, titlePrefix in
            guard let self else { return }
            self.historyRecords = CleanerService.loadHistory()
            self.presentCleanupOutcome(outcome, titlePrefix: titlePrefix)
        }
        spaceLensStore.onRefreshPermissionAndQueryFDA = { [weak self] in
            guard let self else { return PermissionManager.hasFullDiskAccess() }
            self.refreshPermissionState()
            return self.hasFullDiskAccess
        }

        devCleanerStore.onStatusBanner = { [weak self] banner in
            self?.statusBanner = banner
        }
        devCleanerStore.onCleanupExecutingChanged = { [weak self] busy in
            self?.isExecutingCleanup = busy
        }
        devCleanerStore.onCleanupCompleted = { [weak self] outcome, titlePrefix in
            guard let self else { return }
            self.historyRecords = CleanerService.loadHistory()
            self.presentCleanupOutcome(outcome, titlePrefix: titlePrefix)
        }
        toolboxStore.onStatusBanner = { [weak self] banner in
            self?.statusBanner = banner
        }
        toolboxStore.onRefreshDisk = { [weak self] in
            self?.diskMonitor.refreshAsync()
        }

        trashWatcher.onTrashDirectoryChanged = { [weak self] in
            self?.diskMonitor.refreshAsync()
        }
        trashWatcher.startMonitoring()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissionState()
                self?.diskMonitor.refreshAsync()
                LoginItemManager.shared.refreshStatus()
            }
        }

        // 若应用由「拖拽 .app 到程序坞图标」冷启动，在主视图初始化完成后立即派发暂存的拖放目标
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let pending = PendingDropURLQueue.shared.drain()
            if !pending.isEmpty {
                self.handleDroppedURLs(pending)
            }
        }
    }

    func refreshPermissionState() {
        hasFullDiskAccess = PermissionManager.hasFullDiskAccess()
    }

    // MARK: - 模块 1：应用扫描与「本体 + 关联残留」合并总体积并发计算

    var filteredApps: [InstalledApp] {
        displayedApps
    }

    /// 用户主动点击「按最新占用重排」横幅后，立即按当前排序规则重排应用列表
    func applyPendingAppOrderRefresh() {
        hasPendingAppOrderRefresh = false
        rebuildDisplayedApps(preserveCurrentOrder: false)
    }

    private func rebuildDisplayedApps(preserveCurrentOrder: Bool = false) {
        let ignoreMgr = UserIgnoreListManager.shared
        var hiddenCount = 0
        var visibleInstalled: [InstalledApp] = []
        visibleInstalled.reserveCapacity(installedApps.count)
        for app in installedApps {
            if ignoreMgr.isIgnored(url: app.bundleURL, bundleIdentifier: app.bundleIdentifier) {
                hiddenCount += 1
            } else {
                visibleInstalled.append(app)
            }
        }
        ignoredAppsCount = hiddenCount

        let q = appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let searchMatched = q.isEmpty ? visibleInstalled : visibleInstalled.filter {
            $0.displayName.lowercased().contains(q)
            || $0.name.lowercased().contains(q)
            || $0.bundleIdentifier.lowercased().contains(q)
        }

        var extCount = 0
        var masCount = 0
        for app in searchMatched {
            if app.installSource == .appStore {
                masCount += 1
            } else {
                extCount += 1
            }
        }
        externalAppsCount = extCount
        appStoreAppsCount = masCount

        let sourceFiltered: [InstalledApp] = {
            switch appSourceFilter {
            case .all:
                return searchMatched
            case .external:
                return searchMatched.filter { $0.installSource == .external }
            case .appStore:
                return searchMatched.filter { $0.installSource == .appStore }
            }
        }()

        let arranged: [InstalledApp]
        if preserveCurrentOrder && !displayedApps.isEmpty {
            var byID: [String: InstalledApp] = [:]
            byID.reserveCapacity(sourceFiltered.count)
            for app in sourceFiltered {
                byID[app.id] = app
            }
            var kept: [InstalledApp] = []
            kept.reserveCapacity(sourceFiltered.count)
            var seenIDs = Set<String>()
            for existing in displayedApps {
                if let updated = byID[existing.id] {
                    kept.append(updated)
                    seenIDs.insert(existing.id)
                }
            }
            let newcomers = sourceFiltered.filter { !seenIDs.contains($0.id) }
            if !newcomers.isEmpty {
                kept.append(contentsOf: InstalledApp.sortApps(newcomers, by: appSortOrder))
            }
            arranged = kept
        } else {
            arranged = InstalledApp.sortApps(sourceFiltered, by: appSortOrder)
            if hasPendingAppOrderRefresh {
                hasPendingAppOrderRefresh = false
            }
        }

        var totalCombined: Int64 = 0
        var totalLeftover: Int64 = 0
        var maxCombined: Int64 = 1
        for app in arranged {
            let comb = app.combinedTotalBytes
            totalCombined += comb
            totalLeftover += (app.leftoverSizeBytes ?? 0)
            if comb > maxCombined {
                maxCombined = comb
            }
        }

        displayedApps = arranged
        displayedCombinedBytes = totalCombined
        displayedLeftoverBytes = totalLeftover
        displayedMaxAppBytes = maxCombined
    }

    var selectedApp: InstalledApp? {
        guard let id = selectedAppID else { return nil }
        return installedApps.first { $0.id == id }
    }

    func loadInstalledApps() async {
        guard !isScanningApps else { return }
        let generation = UUID()
        appScanGeneration = generation
        cachedLeftoversByAppID.removeAll()
        sharedLeftoverSnapshot = nil
        hasPendingAppOrderRefresh = false
        isScanningApps = true

        let (scanned, envSnapshot) = await Task.detached(priority: .userInitiated) { () -> ([InstalledApp], LeftoverEnvironmentSnapshot) in
            let apps = AppScanner.scanInstalledApps(includeAppleAppsInApplicationsFolder: false)
            let snap = LeftoverScanner.captureEnvironmentSnapshot(installedApps: apps)
            return (apps, snap)
        }.value

        guard appScanGeneration == generation else { return }
        sharedLeftoverSnapshot = envSnapshot
        installedApps = scanned
        isScanningApps = false

        if let currentID = selectedAppID, scanned.contains(where: { $0.id == currentID }) {
            await scanLeftoversForSelectedApp()
        } else if let first = displayedApps.first {
            selectedAppID = first.id
            await scanLeftoversForSelectedApp()
        } else {
            currentAppLeftovers = []
        }

        // 启动后台高并发残留体积预扫描，共享单次内存索引快照并批量合并写回，消除 UI 重绘风暴
        Task {
            await precomputeAllLeftoverSizes(for: scanned, snapshot: envSnapshot, generation: generation)
        }
    }

    private func precomputeAllLeftoverSizes(
        for apps: [InstalledApp],
        snapshot: LeftoverEnvironmentSnapshot,
        generation: UUID
    ) async {
        guard !apps.isEmpty else { return }
        isCalculatingCombinedSizes = true
        combinedSizeCalculatedCount = 0

        // 温和并发度（4 路 + 磁盘 I/O 礼让），确保后台汇总应用残留体积时绝不拖慢其他运行中软件
        let chunkSize = 4
        var startIndex = 0

        while startIndex < apps.count {
            guard appScanGeneration == generation else {
                isCalculatingCombinedSizes = false
                return
            }
            let endIndex = min(startIndex + chunkSize, apps.count)
            let batch = Array(apps[startIndex..<endIndex])
            let allSnapshot = apps

            let batchResults = await Task.detached(priority: .utility) { () -> [(appID: String, items: [LeftoverItem], exactHighLeftoverBytes: Int64, leftoverCount: Int)] in
                await withTaskGroup(
                    of: (String, [LeftoverItem], Int64, Int).self,
                    returning: [(String, [LeftoverItem], Int64, Int)].self
                ) { group in
                    for app in batch {
                        group.addTask(priority: .utility) {
                            let fullItems = SystemResourceThrottle.withDiskIOThrottle {
                                LeftoverScanner.scanLeftovers(
                                    for: app,
                                    includeAppBundleItself: true,
                                    otherInstalledApps: allSnapshot,
                                    snapshot: snapshot
                                )
                            }
                            let associatedOnly = fullItems.filter { $0.category != .appBundle }
                            let confidentBytes = associatedOnly
                                .filter { $0.confidence == .exact || $0.confidence == .high }
                                .reduce(Int64(0)) { $0 + $1.sizeBytes }
                            return (app.id, fullItems, confidentBytes, associatedOnly.count)
                        }
                    }

                    var collected: [(String, [LeftoverItem], Int64, Int)] = []
                    collected.reserveCapacity(batch.count)
                    for await res in group {
                        collected.append(res)
                    }
                    return collected
                }
            }.value

            guard appScanGeneration == generation else {
                isCalculatingCombinedSizes = false
                return
            }

            // 本地副本一次性修改后单次写回 @Published，每批只触发 1 次 SwiftUI 视图刷新
            var updatedApps = installedApps
            var idToIndex: [String: Int] = [:]
            idToIndex.reserveCapacity(updatedApps.count)
            for (i, a) in updatedApps.enumerated() {
                idToIndex[a.id] = i
            }

            for entry in batchResults {
                cachedLeftoversByAppID[entry.appID] = entry.items
                if let idx = idToIndex[entry.appID] {
                    updatedApps[idx].leftoverSizeBytes = entry.exactHighLeftoverBytes
                    updatedApps[idx].leftoverItemCount = entry.leftoverCount
                }
                if selectedAppID == entry.appID && currentAppLeftovers.isEmpty {
                    currentAppLeftovers = entry.items
                }
            }
            // 后台残留算力回写期间冻结行顺序，避免列表在用户鼠标下方跳动；仅原地更新体积与汇总数字
            suppressAppAutoResort = true
            installedApps = updatedApps
            suppressAppAutoResort = false
            combinedSizeCalculatedCount += batchResults.count
            startIndex = endIndex
        }

        isCalculatingCombinedSizes = false
        if appSortOrder == .combinedSizeDesc || appSortOrder == .leftoverSizeDesc {
            let currentIDs = displayedApps.map(\.id)
            let latestSortedIDs = InstalledApp.sortApps(displayedApps, by: appSortOrder).map(\.id)
            hasPendingAppOrderRefresh = (currentIDs != latestSortedIDs)
        }
    }

    func selectApp(_ app: InstalledApp) {
        guard selectedAppID != app.id else { return }
        selectedAppID = app.id
        if let cached = cachedLeftoversByAppID[app.id] {
            currentAppLeftovers = cached
            isScanningLeftovers = false
            return
        }
        Task {
            await scanLeftoversForSelectedApp()
        }
    }

    func scanLeftoversForSelectedApp() async {
        guard let app = selectedApp else {
            currentAppLeftovers = []
            return
        }
        if let cached = cachedLeftoversByAppID[app.id] {
            currentAppLeftovers = cached
            return
        }

        isScanningLeftovers = true
        let allAppsSnapshot = installedApps
        let envSnap = sharedLeftoverSnapshot
        let targetID = app.id
        let items = await Task.detached(priority: .userInitiated) {
            LeftoverScanner.scanLeftovers(
                for: app,
                includeAppBundleItself: true,
                otherInstalledApps: allAppsSnapshot,
                snapshot: envSnap
            )
        }.value

        cachedLeftoversByAppID[targetID] = items
        if let idx = installedApps.firstIndex(where: { $0.id == targetID }) {
            let assoc = items.filter { $0.category != .appBundle }
            var updated = installedApps
            updated[idx].leftoverSizeBytes = assoc
                .filter { $0.confidence == .exact || $0.confidence == .high }
                .reduce(Int64(0)) { $0 + $1.sizeBytes }
            updated[idx].leftoverItemCount = assoc.count
            suppressAppAutoResort = true
            installedApps = updated
            suppressAppAutoResort = false
        }

        if selectedAppID == targetID {
            currentAppLeftovers = items
        }
        isScanningLeftovers = false
    }

    func toggleLeftoverSelection(itemID: String) {
        guard let idx = currentAppLeftovers.firstIndex(where: { $0.id == itemID }) else { return }
        currentAppLeftovers[idx].isSelected.toggle()
        if let appID = selectedAppID {
            cachedLeftoversByAppID[appID] = currentAppLeftovers
        }
    }

    func setAllLeftoversSelection(_ selected: Bool, onlyExactAndHigh: Bool = false) {
        var updated = currentAppLeftovers
        for idx in updated.indices {
            if onlyExactAndHigh {
                let conf = updated[idx].confidence
                updated[idx].isSelected = (conf == .exact || conf == .high)
            } else {
                updated[idx].isSelected = selected
            }
        }
        currentAppLeftovers = updated
        if let appID = selectedAppID {
            cachedLeftoversByAppID[appID] = updated
        }
    }

    /// 重装修复保数据模式：仅勾选应用本体 (.app) 与纯缓存/日志/窗口快照，100% 取消勾选聊天记录、账号存档与偏好设置！
    func setReinstallKeepUserDataSelection() {
        let safeReinstallCategories: Set<LeftoverCategory> = [
            .appBundle, .caches, .savedState, .logsAndCrash, .httpWebKit
        ]
        var updated = currentAppLeftovers
        for idx in updated.indices {
            let item = updated[idx]
            let isConfident = (item.confidence == .exact || item.confidence == .high)
            updated[idx].isSelected = isConfident && safeReinstallCategories.contains(item.category)
        }
        currentAppLeftovers = updated
        if let appID = selectedAppID {
            cachedLeftoversByAppID[appID] = updated
        }
    }

    func executeAppUninstall() async {
        guard let app = selectedApp else { return }
        let selectedItems = currentAppLeftovers.filter(\.isSelected)
        guard !selectedItems.isEmpty else { return }

        isExecutingCleanup = true
        let terminated = await CleanerService.terminateRunningAppIfNeeded(app)
        guard terminated else {
            isExecutingCleanup = false
            statusBanner = StatusBanner(
                isWarning: true,
                title: "已暂停卸载「\(app.displayName)」",
                detail: "该应用当前仍在运行且未响应优雅退出（可能有未保存文档）。已将其切到前台，请先保存并退出后再卸载，避免数据丢失。"
            )
            return
        }

        let appName = app.displayName
        let bundleID = app.bundleIdentifier
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: selectedItems,
                targetName: appName,
                bundleIdentifier: bundleID,
                operationType: "应用连根卸载"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "「\(appName)」清理完成")

        // 增量更新内存态，避免全盘重扫导致列表闪动与丢失浏览位置
        let trashedPaths = Set((outcome.record?.entries ?? []).map(\.originalPath))
        let appBundleStdPath = app.bundleURL.standardizedFileURL.path
        let removedAppBundle = trashedPaths.contains(appBundleStdPath) || !FileManager.default.fileExists(atPath: appBundleStdPath)

        if removedAppBundle {
            cachedLeftoversByAppID.removeValue(forKey: app.id)
            let previousIndex = displayedApps.firstIndex(where: { $0.id == app.id }) ?? 0
            suppressAppAutoResort = true
            installedApps.removeAll { $0.id == app.id }
            suppressAppAutoResort = false
            if !displayedApps.isEmpty {
                let nextIdx = min(previousIndex, displayedApps.count - 1)
                selectApp(displayedApps[nextIdx])
            } else {
                selectedAppID = nil
                currentAppLeftovers = []
            }
        } else if !trashedPaths.isEmpty {
            let remaining = currentAppLeftovers.filter { !trashedPaths.contains($0.path) }
            currentAppLeftovers = remaining
            cachedLeftoversByAppID[app.id] = remaining
            if let idx = installedApps.firstIndex(where: { $0.id == app.id }) {
                let assoc = remaining.filter { $0.category != .appBundle }
                var updated = installedApps
                updated[idx].leftoverSizeBytes = assoc
                    .filter { $0.confidence == .exact || $0.confidence == .high }
                    .reduce(Int64(0)) { $0 + $1.sizeBytes }
                updated[idx].leftoverItemCount = assoc.count
                suppressAppAutoResort = true
                installedApps = updated
                suppressAppAutoResort = false
            }
        }
    }

    // MARK: - 模块 3：孤儿残留扫描与清理

    var filteredOrphanGroups: [OrphanGroup] {
        let q = orphanSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return orphanGroups }
        return orphanGroups.filter { grp in
            grp.displayTitle.lowercased().contains(q)
            || grp.identifierHint.lowercased().contains(q)
            || grp.items.contains(where: { $0.path.lowercased().contains(q) })
        }
    }

    func cancelOrphanScan() {
        orphanScanGen = UUID()
        isScanningOrphans = false
    }

    func runOrphanScan() async {
        let gen = UUID()
        orphanScanGen = gen
        isScanningOrphans = true
        let groups = await Task.detached(priority: .userInitiated) {
            OrphanScanner.scanOrphans()
        }.value
        guard orphanScanGen == gen else { return }
        orphanGroups = groups
        hasScannedOrphansOnce = true
        isScanningOrphans = false
    }

    func toggleOrphanItem(groupID: String, itemID: String) {
        guard let gIdx = orphanGroups.firstIndex(where: { $0.id == groupID }),
              let iIdx = orphanGroups[gIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        orphanGroups[gIdx].items[iIdx].isSelected.toggle()
    }

    func setOrphanGroupSelection(groupID: String, selected: Bool) {
        guard let gIdx = orphanGroups.firstIndex(where: { $0.id == groupID }) else { return }
        var updated = orphanGroups
        for iIdx in updated[gIdx].items.indices {
            updated[gIdx].items[iIdx].isSelected = selected
        }
        orphanGroups = updated
    }

    func executeSelectedOrphansCleanup() async {
        let selectedItems = orphanGroups.flatMap(\.items).filter(\.isSelected)
        guard !selectedItems.isEmpty else { return }

        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: selectedItems,
                targetName: "孤儿残留批量清理 (\(selectedItems.count) 项)",
                bundleIdentifier: nil,
                operationType: "孤儿残留清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "孤儿残留清理完成")

        // 增量剔除已成功移入废纸篓的孤儿条目，避免全盘重扫闪动
        let trashedPaths = Set((outcome.record?.entries ?? []).map(\.originalPath))
        if !trashedPaths.isEmpty {
            orphanGroups = orphanGroups.compactMap { group -> OrphanGroup? in
                let remaining = group.items.filter { !trashedPaths.contains($0.path) }
                guard !remaining.isEmpty else { return nil }
                var copy = group
                copy.items = remaining
                return copy
            }
        }
    }

    // MARK: - 模块 4：后台守护进程与安装收据管理

    var filteredServiceEntries: [SystemServiceEntry] {
        let q = serviceSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return serviceEntries.filter { entry in
            let modeMatch: Bool = {
                switch serviceFilter {
                case .all: return true
                case .orphanOnly: return entry.isOrphaned
                case .daemons: return entry.kind == .systemDaemon
                case .agents: return entry.kind == .userAgent || entry.kind == .systemAgent
                case .helpers: return entry.kind == .privilegedHelper
                case .receipts: return entry.kind == .pkgReceipt
                }
            }()
            guard modeMatch else { return false }
            guard !q.isEmpty else { return true }
            return entry.label.lowercased().contains(q)
                || entry.fileURL.path.lowercased().contains(q)
                || (entry.matchedAppName?.lowercased().contains(q) ?? false)
        }
    }

    func runSystemServicesScan() async {
        guard !isScanningServices else { return }
        isScanningServices = true
        if installedApps.isEmpty {
            installedApps = await Task.detached(priority: .userInitiated) {
                AppScanner.scanInstalledApps()
            }.value
        }
        let appsSnapshot = installedApps
        let entries = await Task.detached(priority: .userInitiated) {
            PkgReceiptInspector.scanSystemServicesAndReceipts(installedApps: appsSnapshot)
        }.value
        serviceEntries = entries
        hasScannedServicesOnce = true
        isScanningServices = false
    }

    func toggleServiceEntrySelection(id: String) {
        guard let idx = serviceEntries.firstIndex(where: { $0.id == id }) else { return }
        if lockHealthyActiveServices && !serviceEntries[idx].isOrphaned {
            return
        }
        serviceEntries[idx].isSelected.toggle()
    }

    func selectOnlyBrokenServices() {
        var updated = serviceEntries
        for idx in updated.indices {
            updated[idx].isSelected = !updated[idx].executableExists
        }
        serviceEntries = updated
    }

    func executeSelectedServicesCleanup() async {
        let chosen = serviceEntries.filter(\.isSelected)
        guard !chosen.isEmpty else { return }

        var leftoverItems: [LeftoverItem] = []
        for entry in chosen {
            let category: LeftoverCategory = {
                switch entry.kind {
                case .userAgent, .systemAgent: return .launchAgents
                case .systemDaemon: return .launchDaemons
                case .privilegedHelper: return .privilegedHelpers
                case .pkgReceipt: return .pkgReceipts
                }
            }()

            leftoverItems.append(
                LeftoverItem(
                    id: entry.fileURL.standardizedFileURL.path,
                    url: entry.fileURL,
                    category: category,
                    confidence: entry.isOrphaned ? .high : .exact,
                    matchReason: entry.kind.rawValue,
                    sizeBytes: SafetyGuard.calculateSizeBytes(at: entry.fileURL),
                    requiresAdmin: entry.requiresAdmin,
                    isSelected: true
                )
            )
            for comp in entry.companionURLs {
                leftoverItems.append(
                    LeftoverItem(
                        id: comp.standardizedFileURL.path,
                        url: comp,
                        category: .pkgReceipts,
                        confidence: .exact,
                        matchReason: "关联 .bom 收据清单",
                        sizeBytes: SafetyGuard.calculateSizeBytes(at: comp),
                        requiresAdmin: true,
                        isSelected: true
                    )
                )
            }
        }

        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: leftoverItems,
                targetName: "后台服务与收据清理 (\(chosen.count) 项)",
                bundleIdentifier: nil,
                operationType: "后台服务与收据清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "服务与收据清理完成")
        await runSystemServicesScan()
    }

    // MARK: - 模块 5：废纸篓联动清理执行

    func executeTrashEventCleanup(_ event: TrashAppDetectionEvent) async {
        let selected = event.leftovers.filter(\.isSelected)
        guard !selected.isEmpty else {
            trashWatcher.activeAlertEvent = nil
            return
        }

        isExecutingCleanup = true
        let appName = event.trashedApp.displayName
        let bundleID = event.trashedApp.bundleIdentifier

        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: selected,
                targetName: appName,
                bundleIdentifier: bundleID,
                operationType: "废纸篓联动残留清理"
            )
        }.value

        isExecutingCleanup = false
        trashWatcher.activeAlertEvent = nil
        trashWatcher.recentDetections.removeAll { $0.id == event.id }
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "已清理「\(appName)」的遗留数据")
    }

    // MARK: - 模块 6：安全边界自检转发接口（状态已抽离至独立 SystemToolboxStore）

    func runSafetySelfAudit() async {
        await toolboxStore.runSafetySelfAudit()
    }

    // MARK: - 模块 1.5：日常系统与应用垃圾扫描与清理

    var filteredSystemJunkItems: [SystemJunkItem] {
        let q = systemJunkSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return systemJunkItems.filter { item in
            if let kindFilter = systemJunkKindFilter, item.kind != kindFilter {
                return false
            }
            guard !q.isEmpty else { return true }
            return item.title.lowercased().contains(q)
                || item.path.lowercased().contains(q)
                || item.subtitle.lowercased().contains(q)
        }
    }

    func totalSystemJunkBytes(for kind: SystemJunkKind) -> Int64 {
        systemJunkItems
            .filter { $0.kind == kind }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    func runSystemJunkScan() async {
        guard !isScanningSystemJunk else { return }
        isScanningSystemJunk = true

        let runningApps = NSWorkspace.shared.runningApplications
        let runningIDs = Set(runningApps.compactMap { $0.bundleIdentifier?.lowercased() })
        let runningNames = Set(runningApps.compactMap { $0.localizedName?.lowercased() })

        let scanned = await Task.detached(priority: .userInitiated) {
            SystemJunkScanner.scanAllSystemJunk(
                runningBundleIDs: runningIDs,
                runningAppNames: runningNames
            )
        }.value

        systemJunkItems = scanned
        hasScannedSystemJunkOnce = true
        isScanningSystemJunk = false
    }

    func toggleSystemJunkSelection(id: String) {
        guard let idx = systemJunkItems.firstIndex(where: { $0.id == id }) else { return }
        systemJunkItems[idx].isSelected.toggle()
    }

    func selectRecommendedSystemJunkOnly() {
        var updated = systemJunkItems
        for idx in updated.indices {
            let item = updated[idx]
            updated[idx].isSelected = (item.safetyTier == .safeAutoReclaim && !item.requiresAdmin)
        }
        systemJunkItems = updated
    }

    func deselectAllSystemJunk() {
        var updated = systemJunkItems
        for idx in updated.indices {
            updated[idx].isSelected = false
        }
        systemJunkItems = updated
    }

    func executeSelectedSystemJunkCleanup() async {
        let chosen = systemJunkItems.filter(\.isSelected)
        guard !chosen.isEmpty else { return }

        let mapped: [LeftoverItem] = chosen.map { item in
            let cat: LeftoverCategory = {
                switch item.kind {
                case .appRuntimeCaches, .sandboxContainerCaches:
                    return .systemJunkCache
                case .crashAndDiagnosticLogs:
                    return .logsAndCrash
                case .savedWindowStates:
                    return .savedState
                case .downloadedInstallers:
                    return .installerPackage
                }
            }()
            return LeftoverItem(
                id: item.id,
                url: item.url,
                category: cat,
                confidence: item.safetyTier == .safeAutoReclaim ? .exact : .high,
                matchReason: "\(item.kind.rawValue) · \(item.title)",
                sizeBytes: item.sizeBytes,
                requiresAdmin: item.requiresAdmin,
                isSelected: true
            )
        }

        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: mapped,
                targetName: "日常垃圾清理 (\(chosen.count) 项)",
                bundleIdentifier: nil,
                operationType: "日常垃圾清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "日常缓存与垃圾已安全移入废纸篓")

        // 增量剔除已移入废纸篓的日常垃圾项，免全盘重扫闪烁
        let trashedPaths = Set((outcome.record?.entries ?? []).map(\.originalPath))
        if !trashedPaths.isEmpty {
            systemJunkItems.removeAll { trashedPaths.contains($0.path) }
        }
    }

    // MARK: - 模块 1.8：大文件雷达与 SHA-256 精确重复文件管理

    private func loadInitialLargeDupScanRoots() {
        if let saved = UserDefaults.standard.stringArray(forKey: Self.savedLargeDupRootsKey), !saved.isEmpty {
            let valid = saved
                .map { URL(fileURLWithPath: $0).standardizedFileURL }
                .filter { FileManager.default.fileExists(atPath: $0.path) && SafetyGuard.validateExplicitFileScanRoot($0) == nil }
            if !valid.isEmpty {
                largeDupScanRoots = valid
                return
            }
        }
        largeDupScanRoots = LargeAndDuplicateScanner.defaultScanDirectories()
        persistLargeDupScanRoots()
    }

    private func persistLargeDupScanRoots() {
        UserDefaults.standard.set(largeDupScanRoots.map(\.path), forKey: Self.savedLargeDupRootsKey)
    }

    func addLargeDupScanFolderViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择要巡检大文件与重复文件的文件夹"
        panel.prompt = "添加文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false

        if panel.runModal() == .OK {
            var added = false
            var rejectedReasons: [String] = []
            for url in panel.urls {
                let std = url.standardizedFileURL
                if let reason = SafetyGuard.validateExplicitFileScanRoot(std) {
                    rejectedReasons.append("\(std.path)：\(reason)")
                    continue
                }
                if !largeDupScanRoots.contains(where: { $0.standardizedFileURL.path == std.path }) {
                    largeDupScanRoots.append(std)
                    added = true
                }
            }
            if !rejectedReasons.isEmpty {
                statusBanner = StatusBanner(
                    isWarning: true,
                    title: "已拦截受保护的系统或配置目录",
                    detail: rejectedReasons.first ?? ""
                )
            }
            if added {
                persistLargeDupScanRoots()
                Task { await runLargeAndDuplicatesScan() }
            }
        }
    }

    func removeLargeDupScanFolder(_ url: URL) {
        largeDupScanRoots.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
        persistLargeDupScanRoots()
        Task { await runLargeAndDuplicatesScan() }
    }

    var filteredLargeFileItems: [LargeFileItem] {
        let q = largeDupSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return largeFileItems.filter { item in
            if let cat = largeFileCategoryFilter, item.category != cat {
                return false
            }
            guard !q.isEmpty else { return true }
            return item.fileName.lowercased().contains(q) || item.path.lowercased().contains(q)
        }
    }

    var filteredDuplicateGroups: [DuplicateFileGroup] {
        let q = largeDupSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return duplicateGroups }
        return duplicateGroups.filter { grp in
            grp.displayTitle.lowercased().contains(q)
            || grp.members.contains(where: { $0.path.lowercased().contains(q) })
        }
    }

    func totalLargeFileBytes(for category: LargeFileCategory) -> Int64 {
        largeFileItems
            .filter { $0.category == category }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    func cancelLargeAndDuplicatesScan() {
        largeDupCancelBox.cancel()
        largeDupScanGen = UUID()
        isScanningLargeDup = false
    }

    func runLargeAndDuplicatesScan() async {
        largeDupCancelBox.cancel()
        let cancelBox = LargeDupCancelBox()
        largeDupCancelBox = cancelBox
        let gen = UUID()
        largeDupScanGen = gen
        isScanningLargeDup = true
        let rootsSnapshot = largeDupScanRoots
        let thresholdBytes = largeFileThreshold.rawValue

        let report = await Task.detached(priority: .userInitiated) {
            LargeAndDuplicateScanner.scan(
                roots: rootsSnapshot,
                largeFileThresholdBytes: thresholdBytes,
                shouldCancel: { cancelBox.isCancelled }
            )
        }.value

        guard largeDupScanGen == gen, !cancelBox.isCancelled else { return }
        largeFileItems = report.largeFiles
        duplicateGroups = report.duplicateGroups
        hasScannedLargeDupOnce = true
        isScanningLargeDup = false
    }

    func toggleLargeFileSelection(id: String) {
        guard let idx = largeFileItems.firstIndex(where: { $0.id == id }) else { return }
        largeFileItems[idx].isSelected.toggle()
    }

    func deselectAllLargeFiles() {
        var updated = largeFileItems
        for idx in updated.indices {
            updated[idx].isSelected = false
        }
        largeFileItems = updated
    }

    func toggleDuplicateMemberSelection(groupID: String, memberID: String) {
        guard let gIdx = duplicateGroups.firstIndex(where: { $0.id == groupID }),
              let mIdx = duplicateGroups[gIdx].members.firstIndex(where: { $0.id == memberID }) else { return }

        let currentlySelected = duplicateGroups[gIdx].members[mIdx].isSelected
        if !currentlySelected {
            let remainingUnchecked = duplicateGroups[gIdx].members.filter { !$0.isSelected }.count
            if remainingUnchecked <= 1 {
                return
            }
        }
        duplicateGroups[gIdx].members[mIdx].isSelected.toggle()
    }

    func autoSelectDuplicateExtrasKeepingOriginal() {
        var updated = duplicateGroups
        for gIdx in updated.indices {
            for mIdx in updated[gIdx].members.indices {
                let keep = updated[gIdx].members[mIdx].isRecommendedKeep || (mIdx == 0)
                updated[gIdx].members[mIdx].isSelected = !keep
            }
            if updated[gIdx].members.allSatisfy(\.isSelected), !updated[gIdx].members.isEmpty {
                updated[gIdx].members[0].isSelected = false
            }
        }
        duplicateGroups = updated
    }

    func deselectAllDuplicates() {
        var updated = duplicateGroups
        for gIdx in updated.indices {
            for mIdx in updated[gIdx].members.indices {
                updated[gIdx].members[mIdx].isSelected = false
            }
        }
        duplicateGroups = updated
    }

    func executeSelectedLargeFilesCleanup() async {
        let chosen = largeFileItems.filter(\.isSelected)
        guard !chosen.isEmpty else { return }
        let rootsSnapshot = largeDupScanRoots
        let payload = chosen.map { (url: $0.url, category: LeftoverCategory.largeFile, sizeBytes: $0.sizeBytes) }

        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveExplicitRegularFilesToTrash(
                entries: payload,
                allowedScanRoots: rootsSnapshot,
                targetName: "大体积文件清理 (\(chosen.count) 个文件)",
                operationType: "大文件清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "已选大文件安全移入废纸篓")
        await runLargeAndDuplicatesScan()
    }

    func executeSelectedDuplicatesCleanup() async {
        var payload: [(url: URL, category: LeftoverCategory, sizeBytes: Int64)] = []
        for group in duplicateGroups {
            let unchecked = group.members.filter { !$0.isSelected }
            guard !unchecked.isEmpty else { continue }
            for member in group.members where member.isSelected {
                payload.append((url: member.url, category: .duplicateFile, sizeBytes: group.eachSizeBytes))
            }
        }
        guard !payload.isEmpty else { return }

        let rootsSnapshot = largeDupScanRoots
        let count = payload.count
        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveExplicitRegularFilesToTrash(
                entries: payload,
                allowedScanRoots: rootsSnapshot,
                targetName: "重复文件去重 (\(count) 个冗余副本)",
                operationType: "重复文件去重"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "重复文件副本已安全移入废纸篓")
        await runLargeAndDuplicatesScan()
    }

    // MARK: - 模块 7：清理审计日志「一键放回原处」与整批还原

    func restoreSingleHistoryEntry(recordID: UUID, trashedPath: String) async {
        guard !isRestoringHistory,
              let rIdx = historyRecords.firstIndex(where: { $0.id == recordID }),
              let entry = historyRecords[rIdx].entries.first(where: { $0.trashedPath == trashedPath && $0.restoredAt == nil }) else {
            return
        }
        let label = URL(fileURLWithPath: entry.originalPath).lastPathComponent
        if CleanerService.isPrivilegedSystemRestorePath(entry.originalPath) {
            pendingHighRiskRestore = PendingHighRiskRestoreRequest(
                recordID: recordID,
                entries: [entry],
                label: label,
                highRiskPaths: [entry.originalPath]
            )
            return
        }
        await performHistoryRestore(recordID: recordID, targetEntries: [entry], label: label)
    }

    func restoreEntireHistoryBatch(recordID: UUID) async {
        guard !isRestoringHistory,
              let record = historyRecords.first(where: { $0.id == recordID }) else {
            return
        }
        let pending = record.entries.filter { $0.restoredAt == nil }
        guard !pending.isEmpty else { return }
        let highRiskPaths = pending
            .map(\.originalPath)
            .filter { CleanerService.isPrivilegedSystemRestorePath($0) }
        if !highRiskPaths.isEmpty {
            pendingHighRiskRestore = PendingHighRiskRestoreRequest(
                recordID: recordID,
                entries: pending,
                label: record.targetName,
                highRiskPaths: highRiskPaths
            )
            return
        }
        await performHistoryRestore(recordID: recordID, targetEntries: pending, label: record.targetName)
    }

    func confirmPendingHighRiskRestore() async {
        guard let req = pendingHighRiskRestore else { return }
        pendingHighRiskRestore = nil
        await performHistoryRestore(recordID: req.recordID, targetEntries: req.entries, label: req.label)
    }

    func cancelPendingHighRiskRestore() {
        pendingHighRiskRestore = nil
    }

    private func performHistoryRestore(
        recordID: UUID,
        targetEntries: [CleanupRecord.TrashedEntry],
        label: String
    ) async {
        isRestoringHistory = true
        let result = await Task.detached(priority: .userInitiated) {
            CleanerService.restoreEntriesFromTrash(entries: targetEntries)
        }.value

        if !result.restoredTrashPaths.isEmpty,
           let rIdx = historyRecords.firstIndex(where: { $0.id == recordID }) {
            let now = Date()
            var updatedRecords = historyRecords
            for eIdx in updatedRecords[rIdx].entries.indices {
                let tPath = updatedRecords[rIdx].entries[eIdx].trashedPath
                if result.restoredTrashPaths.contains(tPath) {
                    updatedRecords[rIdx].entries[eIdx].restoredAt = now
                }
            }
            historyRecords = updatedRecords
            CleanerService.saveHistory(updatedRecords)
        }

        isRestoringHistory = false
        diskMonitor.refreshAsync()

        if result.failedItems.isEmpty {
            statusBanner = StatusBanner(
                isWarning: false,
                title: "已将「\(label)」安全放回原处",
                detail: "成功原位恢复 \(result.restoredCount) 项（共 \(ByteFormatter.string(from: result.restoredBytes))）。"
            )
        } else if result.restoredCount > 0 {
            let firstErr = result.failedItems.first?.reason ?? ""
            statusBanner = StatusBanner(
                isWarning: true,
                title: "「\(label)」已恢复 \(result.restoredCount) 项（跳过 \(result.failedItems.count) 项）",
                detail: "跳过原因：\(firstErr)"
            )
        } else {
            let firstErr = result.failedItems.first?.reason ?? "文件不在废纸篓中"
            statusBanner = StatusBanner(
                isWarning: true,
                title: "未能原位恢复「\(label)」",
                detail: firstErr
            )
        }

        if result.restoredAnyAppBundle {
            await loadInstalledApps()
        }
    }

    func clearAllCleanupHistory() {
        CleanerService.clearHistory()
        historyRecords = []
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已清空历史审计记录",
            detail: "仅清除本工具台账列表，系统废纸篓内尚未清倒的文件仍完好保留。"
        )
    }

    // MARK: - 模块 1.6：磁盘空间透视雷达转发接口（状态已抽离至独立 SpaceLensStore）

    func runSpaceLensScan() async {
        await spaceLensStore.runScan()
    }

    func stepUpSpaceLensParent() {
        spaceLensStore.stepUpParent()
    }

    // MARK: - 模块 1.3：通用二进制架构无损瘦身控制流

    var filteredUniversalCandidates: [UniversalThinCandidateApp] {
        let q = universalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return universalCandidates.filter { item in
            switch universalFilterMode {
            case .all:
                break
            case .eligibleOnly:
                if item.isLocked { return false }
            case .appStoreShielded:
                if item.immunity != .appStoreProtected { return false }
            }

            guard !q.isEmpty else { return true }
            return item.app.displayName.lowercased().contains(q)
                || item.app.name.lowercased().contains(q)
                || item.app.bundleIdentifier.lowercased().contains(q)
        }
    }

    func runUniversalBinaryScan() async {
        guard !isScanningUniversalApps else { return }
        isScanningUniversalApps = true

        let runningApps = NSWorkspace.shared.runningApplications
        let runIDs = Set(runningApps.compactMap { $0.bundleIdentifier?.lowercased() })
        let runPaths = Set(runningApps.compactMap { $0.bundleURL?.standardizedFileURL.path })

        let report = await Task.detached(priority: .userInitiated) {
            UniversalBinaryScanner.scanAllInstalledApps(
                runningBundleIDs: runIDs,
                runningBundlePaths: runPaths
            )
        }.value

        universalCandidates = report.candidates
        universalSingleArchCount = report.alreadySingleArchCount
        hasScannedUniversalAppsOnce = true
        isScanningUniversalApps = false
    }

    func toggleUniversalAppSelection(id: String) {
        guard let idx = universalCandidates.firstIndex(where: { $0.id == id }),
              !universalCandidates[idx].isLocked else { return }
        universalCandidates[idx].isSelected.toggle()
    }

    func selectRecommendedUniversalApps() {
        var updated = universalCandidates
        for idx in updated.indices {
            let item = updated[idx]
            // 推荐勾选自动避开正在运行及包含 Electron/CEF 自检框架的应用，引导小白先瘦身纯原生标准应用
            updated[idx].isSelected = (!item.isLocked && !item.isRunning && !item.hasSelfCheckRuntimeHint && item.reclaimableBytes >= 5_000_000)
        }
        universalCandidates = updated
    }

    func deselectAllUniversalApps() {
        var updated = universalCandidates
        for idx in updated.indices {
            updated[idx].isSelected = false
        }
        universalCandidates = updated
    }

    func executeSelectedUniversalThinning() async {
        let chosen = universalCandidates.filter { $0.isSelected && !$0.isLocked }
        guard !chosen.isEmpty else { return }

        isExecutingCleanup = true
        var readyToThin: [UniversalThinCandidateApp] = []
        var skippedRunningNames: [String] = []
        for cand in chosen {
            if cand.isRunning {
                let terminated = await CleanerService.terminateRunningAppIfNeeded(cand.app)
                if terminated {
                    readyToThin.append(cand)
                } else {
                    skippedRunningNames.append(cand.app.displayName)
                }
            } else {
                readyToThin.append(cand)
            }
        }

        guard !readyToThin.isEmpty else {
            isExecutingCleanup = false
            let names = skippedRunningNames.joined(separator: "、")
            statusBanner = StatusBanner(
                isWarning: true,
                title: "已暂停架构瘦身（目标应用仍在运行）",
                detail: "\(names) 未响应优雅退出（可能有未保存内容）。已将其切到前台，请先保存并退出后再执行瘦身。"
            )
            return
        }

        // 面向普通用户 100% 强制开启 APFS 零拷贝原版废纸篓备份，杜绝无备份直接覆盖风险
        backupBeforeUniversalThin = true
        let targetCandidates = readyToThin
        let outcome = await Task.detached(priority: .userInitiated) {
            UniversalBinaryScanner.executeThinning(
                candidates: targetCandidates,
                backupOriginalAppToTrash: true
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        diskMonitor.refreshAsync()

        let skippedCount = outcome.failedItems.count + skippedRunningNames.count
        if skippedCount == 0 {
            statusBanner = StatusBanner(
                isWarning: false,
                title: "已完成 \(outcome.succeededCount) 款应用无损架构瘦身（缩减 \(ByteFormatter.string(from: outcome.freedBytes))）",
                detail: "原版应用已通过 APFS 零拷贝备份至废纸篓（请先启动软件确认正常再清空废纸篓释放空间，也可随时在「清理审计日志」一键放回原处）。"
            )
        } else {
            let reasonDetail: String
            if !skippedRunningNames.isEmpty {
                reasonDetail = "仍在运行未退出：\(skippedRunningNames.joined(separator: "、"))"
            } else {
                reasonDetail = outcome.failedItems.first?.reason ?? "部分应用未授权"
            }
            statusBanner = StatusBanner(
                isWarning: true,
                title: "架构瘦身完成 \(outcome.succeededCount) 款（跳过 \(skippedCount) 款）",
                detail: "累计缩减 \(ByteFormatter.string(from: outcome.freedBytes))；原因：\(reasonDetail)"
            )
        }

        await runUniversalBinaryScan()
        await loadInstalledApps()
    }

    // MARK: - 模块 0：一键安全体检控制流

    func cancelSmartCareScan() {
        smartCareCancelBox.cancel()
        smartCareScanGen = UUID()
        isScanningSmartCare = false
    }

    func runSmartCareScan() async {
        smartCareCancelBox.cancel()
        let cancelBox = LargeDupCancelBox()
        smartCareCancelBox = cancelBox
        let gen = UUID()
        smartCareScanGen = gen
        isScanningSmartCare = true

        let runningApps = NSWorkspace.shared.runningApplications
        let runIDs = Set(runningApps.compactMap { $0.bundleIdentifier?.lowercased() })
        let runNames = Set(runningApps.compactMap { $0.localizedName?.lowercased() })

        let report = await Task.detached(priority: .utility) {
            SmartCareScanner.runScan(
                runningBundleIDs: runIDs,
                runningAppNames: runNames,
                includeGlobalDevAndOrphans: true,
                shouldCancel: { cancelBox.isCancelled }
            )
        }.value

        guard smartCareScanGen == gen, !cancelBox.isCancelled else { return }
        smartCareReport = report
        hasScannedSmartCareOnce = true
        isScanningSmartCare = false
    }

    func toggleSmartCareBucket(kind: SmartCareBucketKind) {
        guard var rep = smartCareReport,
              let idx = rep.buckets.firstIndex(where: { $0.kind == kind }),
              !rep.buckets[idx].items.isEmpty else { return }
        rep.buckets[idx].isSelected.toggle()
        smartCareReport = rep
    }

    func executeSmartCareCleanup() async {
        guard let rep = smartCareReport else { return }
        let chosen = rep.selectedItems
        guard !chosen.isEmpty else { return }

        isExecutingCleanup = true
        let count = chosen.count
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: chosen,
                targetName: "一键安全体检清理 (\(count) 项纯缓存)",
                bundleIdentifier: nil,
                operationType: "一键安全体检清理"
            )
        }.value

        isExecutingCleanup = false
        lastSmartCareFreedBytes = outcome.freedBytes
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "一键安全体检清理完成")
        await runSmartCareScan()
    }

    // MARK: - 拖放 .app 连根卸载、永久忽略白名单与全局快捷键控制流

    /// 响应全窗口 SwiftUI .onDrop 拖放事件（无需 @State，高亮态统一由 ViewModel 托管）
    func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let fileType = UTType.fileURL.identifier
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(fileType) }
        guard !matching.isEmpty else { return false }

        Task {
            var resolvedURLs: [URL] = []
            for provider in matching {
                if let url = await Self.extractFileURL(from: provider) {
                    resolvedURLs.append(url)
                }
            }
            if !resolvedURLs.isEmpty {
                await MainActor.run {
                    self.handleDroppedURLs(resolvedURLs)
                }
            }
        }
        return true
    }

    private static func extractFileURL(from provider: NSItemProvider) async -> URL? {
        let typeID = UTType.fileURL.identifier
        return await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let nsurl = item as? NSURL {
                    continuation.resume(returning: nsurl as URL)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// 通过文件面板手动挑选任意目录（如下载或桌面）的第三方 .app 执行连根卸载分析
    func pickExternalAppBundleToUninstall() {
        let panel = NSOpenPanel()
        panel.title = "选择要深度分析残留并连根卸载的应用程序 (.app)"
        panel.prompt = "分析关联残留"
        panel.allowedContentTypes = [.applicationBundle]
        panel.treatsFilePackagesAsDirectories = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let chosenURL = panel.url {
            handleDroppedURLs([chosenURL])
        }
    }

    /// 统一处理拖入窗口、拖上 Dock 图标或文件面板选中的 .app 应用包
    func handleDroppedURLs(_ urls: [URL]) {
        AppDelegate.shared?.showMainConsoleWindow()

        guard let targetURL = urls.first(where: { $0.pathExtension.lowercased() == "app" }) ?? urls.first else {
            return
        }

        if let rejectReason = SafetyGuard.validateDroppedAppBundle(targetURL) {
            statusBanner = StatusBanner(
                isWarning: true,
                title: "防误删安全引擎已拦截该拖放项目",
                detail: rejectReason
            )
            return
        }

        let unignored = UserIgnoreListManager.shared.removeAppIgnoreIfPresent(
            bundleURL: targetURL,
            bundleIdentifier: ""
        )
        if unignored {
            ignoredEntries = UserIgnoreListManager.shared.allEntries()
        }

        Task {
            let inspected = await Task.detached(priority: .userInitiated) {
                AppScanner.inspectSingleAppBundle(at: targetURL, isInTrash: false)
            }.value

            guard let app = inspected, !app.isAppleProtected else {
                statusBanner = StatusBanner(
                    isWarning: true,
                    title: "无法加载该应用进行卸载",
                    detail: "该应用属于受保护的系统组件或包结构不完整。"
                )
                return
            }

            if UserIgnoreListManager.shared.removeAppIgnoreIfPresent(
                bundleURL: app.bundleURL,
                bundleIdentifier: app.bundleIdentifier
            ) {
                ignoredEntries = UserIgnoreListManager.shared.allEntries()
            }

            appSearchQuery = ""
            appSourceFilter = .all
            cachedLeftoversByAppID.removeValue(forKey: app.id)

            var updated = installedApps
            if let existingIdx = updated.firstIndex(where: { $0.id == app.id }) {
                updated[existingIdx] = app
            } else {
                updated.insert(app, at: 0)
            }
            installedApps = updated
            selectedSection = .uninstaller
            selectedAppID = app.id

            await scanLeftoversForSelectedApp()

            let assocCount = max(0, currentAppLeftovers.count - 1)
            statusBanner = StatusBanner(
                isWarning: false,
                title: "已载入拖放应用「\(app.displayName)」",
                detail: "共检出 \(assocCount) 处关联残留路径，核对右侧列表后即可安全移入废纸篓。"
            )
        }
    }

    /// ⌘R 全局快捷键：刷新当前所在模块
    func refreshCurrentSection() {
        Task {
            switch selectedSection {
            case .smartCare:
                await runSmartCareScan()
            case .uninstaller:
                await loadInstalledApps()
            case .universalThinning:
                await runUniversalBinaryScan()
            case .systemJunk:
                await runSystemJunkScan()
            case .spaceLens:
                await runSpaceLensScan()
            case .largeAndDuplicates:
                await runLargeAndDuplicatesScan()
            case .developerCaches:
                await devCleanerStore.refreshActiveTab()
            case .orphans:
                await runOrphanScan()
            case .systemToolbox:
                await scanLocalTimeMachineSnapshots()
                diskMonitor.refreshAsync()
            case .daemonsAndReceipts:
                await runSystemServicesScan()
            case .trashMonitor:
                diskMonitor.refreshAsync()
                memoryMonitor.refreshAsync(includeTopProcesses: true)
                cpuMonitor.refreshAsync(includeTopProcesses: true)
            case .safetyAudit:
                await runSafetySelfAudit()
            case .history:
                historyRecords = CleanerService.loadHistory()
            }
        }
    }

    // MARK: - 永久忽略白名单增删动作

    func ignoreInstalledApp(_ app: InstalledApp) {
        let ok = UserIgnoreListManager.shared.addIgnore(
            kind: .appBundle,
            title: app.displayName,
            url: app.bundleURL,
            bundleIdentifier: app.bundleIdentifier,
            note: "应用卸载与架构瘦身列表中永久隐藏"
        )
        guard ok else { return }
        ignoredEntries = UserIgnoreListManager.shared.allEntries()
        universalCandidates.removeAll { $0.id == app.id }
        rebuildDisplayedApps()
        if selectedAppID == app.id {
            if let next = displayedApps.first {
                selectApp(next)
            } else {
                selectedAppID = nil
                currentAppLeftovers = []
            }
        }
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已将「\(app.displayName)」加入永久忽略白名单",
            detail: "后续扫描将自动豁免隐藏该应用；可随时在「安全边界自检」页面一键恢复显示。"
        )
    }

    func ignoreSystemJunkItem(_ item: SystemJunkItem) {
        let ok = UserIgnoreListManager.shared.addIgnore(
            kind: .cacheOrJunk,
            title: item.title,
            url: item.url,
            note: item.kind.rawValue
        )
        guard ok else { return }
        ignoredEntries = UserIgnoreListManager.shared.allEntries()
        systemJunkItems.removeAll { $0.id == item.id }
        removeIgnoredURLFromSmartCare(item.url)
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已忽略「\(item.title)」",
            detail: "日常垃圾与一键安全体检将不再提示此目录；可在「安全边界自检」中随时恢复。"
        )
    }

    func ignoreOrphanGroup(_ group: OrphanGroup) {
        let ok = UserIgnoreListManager.shared.addIgnore(
            kind: .orphanGroup,
            title: "\(group.displayTitle) (\(group.identifierHint))",
            bundleIdentifier: group.identifierHint,
            customKey: "orphan:\(group.id)",
            note: "孤儿残留分组（共 \(group.items.count) 处路径）永久豁免保护"
        )
        guard ok else { return }
        ignoredEntries = UserIgnoreListManager.shared.allEntries()
        orphanGroups.removeAll { $0.id == group.id }
        for item in group.items {
            removeIgnoredURLFromSmartCare(item.url)
        }
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已将孤儿分组「\(group.displayTitle)」加入保护白名单",
            detail: "以后扫描孤儿残留与一键体检将自动跳过该分组；可在「安全边界自检」随时恢复。"
        )
    }

    func ignoreDevCacheItem(_ item: DevCacheItem) {
        let ok = UserIgnoreListManager.shared.addIgnore(
            kind: .fileOrDevItem,
            title: item.title,
            url: item.url,
            note: item.ecosystem.rawValue
        )
        guard ok else { return }
        ignoredEntries = UserIgnoreListManager.shared.allEntries()
        devCleanerStore.removeDevCacheItem(id: item.id)
        removeIgnoredURLFromSmartCare(item.url)
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已忽略开发缓存「\(item.title)」",
            detail: "后续开发者缓存与一键体检将自动跳过此目录；可在「安全边界自检」随时恢复。"
        )
    }

    func removeIgnoredEntry(_ entry: IgnoredEntry) {
        UserIgnoreListManager.shared.removeIgnore(id: entry.id)
        ignoredEntries = UserIgnoreListManager.shared.allEntries()
        rebuildDisplayedApps()
        if selectedAppID == nil, let first = displayedApps.first {
            selectApp(first)
        }
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已从白名单恢复「\(entry.title)」",
            detail: "重新扫描对应模块后即可再次看到该项目。"
        )
    }

    func clearAllIgnoredEntries() {
        UserIgnoreListManager.shared.clearAll()
        ignoredEntries = []
        rebuildDisplayedApps()
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已清空个人永久忽略白名单",
            detail: "所有曾被隐藏的应用与缓存目录均已恢复正常扫描。"
        )
    }

    private func removeIgnoredURLFromSmartCare(_ url: URL) {
        guard var rep = smartCareReport else { return }
        let targetCanonical = url.resolvingSymlinksInPath().path
        for bIdx in rep.buckets.indices {
            rep.buckets[bIdx].items.removeAll { item in
                let itemCanonical = item.url.resolvingSymlinksInPath().path
                return itemCanonical == targetCanonical || itemCanonical.hasPrefix(targetCanonical + "/")
            }
            if rep.buckets[bIdx].items.isEmpty {
                rep.buckets[bIdx].isSelected = false
            }
        }
        smartCareReport = rep
    }

    // MARK: - 模块 8：系统急救工具箱转发接口（状态已抽离至独立 SystemToolboxStore）

    func scanLocalTimeMachineSnapshots() async {
        await toolboxStore.scanLocalTimeMachineSnapshots()
    }

    // MARK: - 通用结果横幅提示

    private func presentCleanupOutcome(_ outcome: CleanupExecutionResult, titlePrefix: String) {
        diskMonitor.refreshAsync()
        if outcome.failedItems.isEmpty {
            statusBanner = StatusBanner(
                isWarning: false,
                title: titlePrefix,
                detail: "已将 \(outcome.succeededCount) 项安全移入废纸篓（预计可腾出 \(ByteFormatter.string(from: outcome.freedBytes))）。确认软件运行正常后清空废纸篓即可真正腾出磁盘空间，也可随时在「清理审计日志」一键放回原处。"
            )
        } else {
            let firstErr = outcome.failedItems.first?.reason ?? "部分项目未授权"
            statusBanner = StatusBanner(
                isWarning: true,
                title: "\(titlePrefix)（成功 \(outcome.succeededCount) 项，跳过 \(outcome.failedItems.count) 项）",
                detail: "已移入废纸篓 \(ByteFormatter.string(from: outcome.freedBytes))（清空废纸篓后真正腾出空间）；跳过原因：\(firstErr)"
            )
        }
    }
}


