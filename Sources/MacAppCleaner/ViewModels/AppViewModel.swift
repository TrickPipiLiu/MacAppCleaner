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
    var undoRecordID: UUID? = nil
}

struct PendingHighRiskRestoreRequest: Identifiable {
    let id = UUID()
    let recordID: UUID
    let entries: [CleanupRecord.TrashedEntry]
    let label: String
    let highRiskPaths: [String]
}

@MainActor
final class AppViewModel: ObservableObject {

    static weak var shared: AppViewModel?

    @Published var selectedSection: SidebarSection = .smartCare {
        didSet {
            if !preferences.isDeveloperMode && AppPreferencesStore.isDeveloperOnlySection(selectedSection) {
                preferences.experienceMode = .developer
            }
        }
    }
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
    @Published private(set) var restrictedSandboxContainerCount: Int = 0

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
    private var smartCareCancelBox = ScanCancellationToken()
    private var orphanScanGen = UUID()
    private var permissionProbeTask: Task<Void, Never>?
    private var hasCountedRestrictedContainersOnce: Bool = false

    // 模块 1.5：日常系统与应用垃圾清理
    @Published var systemJunkItems: [SystemJunkItem] = []
    @Published var isScanningSystemJunk: Bool = false
    @Published var hasScannedSystemJunkOnce: Bool = false
    @Published var systemJunkKindFilter: SystemJunkKind? = nil
    @Published var systemJunkSearchQuery: String = ""

    // 模块 3：孤儿残留清理
    @Published var orphanGroups: [OrphanGroup] = []
    @Published var isScanningOrphans: Bool = false
    @Published var hasScannedOrphansOnce: Bool = false
    @Published var orphanSearchQuery: String = ""

    // 全局清理执行状态与横幅通知
    @Published var isExecutingCleanup: Bool = false
    @Published var statusBanner: StatusBanner?
    @Published var showAppUninstallConfirm: Bool = false
    @Published var showSystemJunkConfirm: Bool = false
    @Published var showOrphansConfirm: Bool = false
    @Published var isManualTrashScanning: Bool = false

    // 独立领域 Store、产品偏好与系统监控器（避免局部高频刷新扩散至无关页面）
    let preferences = AppPreferencesStore()
    let spaceLensStore = SpaceLensStore()
    let devCleanerStore = DevCleanerStore()
    let toolboxStore = SystemToolboxStore()
    let universalThinningStore = UniversalThinningStore()
    let largeDuplicateStore = LargeDuplicateStore()
    let daemonAndReceiptStore = DaemonAndReceiptStore()
    let historyStore = CleanupHistoryStore()
    let trashWatcher = TrashWatcher()
    let diskMonitor = DiskSpaceMonitor()
    let memoryMonitor = MemoryPressureMonitor()
    let cpuMonitor = CPUUsageMonitor()

    init() {
        Self.shared = self
        refreshPermissionState()
        ignoredEntries = UserIgnoreListManager.shared.allEntries()

        wireCoordinatedStore(universalThinningStore)
        wireCoordinatedStore(largeDuplicateStore)
        wireCoordinatedStore(daemonAndReceiptStore)
        wireCoordinatedStore(historyStore)

        universalThinningStore.onReloadHistory = { [weak self] in
            self?.historyStore.reload()
        }
        universalThinningStore.onReloadInstalledApps = { [weak self] in
            await self?.loadInstalledApps()
        }
        daemonAndReceiptStore.installedAppsProvider = { [weak self] in
            guard let self else { return AppScanner.scanInstalledApps() }
            if self.installedApps.isEmpty {
                self.installedApps = await Task.detached(priority: .userInitiated) {
                    AppScanner.scanInstalledApps()
                }.value
            }
            return self.installedApps
        }
        historyStore.onReloadInstalledApps = { [weak self] in
            await self?.loadInstalledApps()
        }

        spaceLensStore.onStatusBanner = { [weak self] banner in
            self?.statusBanner = banner
        }
        spaceLensStore.onCleanupExecutingChanged = { [weak self] busy in
            self?.isExecutingCleanup = busy
        }
        spaceLensStore.onCleanupCompleted = { [weak self] outcome, titlePrefix in
            guard let self else { return }
            self.historyStore.reload()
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
            self.historyStore.reload()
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

    private func wireCoordinatedStore(_ store: CleanupCoordinatedStore) {
        store.onStatusBanner = { [weak self] banner in
            self?.statusBanner = banner
        }
        store.onCleanupExecutingChanged = { [weak self] busy in
            self?.isExecutingCleanup = busy
        }
        store.onCleanupCompleted = { [weak self] outcome, titlePrefix in
            guard let self else { return }
            self.historyStore.reload()
            self.presentCleanupOutcome(outcome, titlePrefix: titlePrefix)
        }
        store.onRefreshDisk = { [weak self] in
            self?.diskMonitor.refreshAsync()
        }
    }

    func refreshPermissionState(forceSandboxRecount: Bool = false) {
        let granted = PermissionManager.hasFullDiskAccess()
        hasFullDiskAccess = granted
        if granted {
            permissionProbeTask?.cancel()
            permissionProbeTask = nil
            restrictedSandboxContainerCount = 0
            hasCountedRestrictedContainersOnce = false
        } else if !hasCountedRestrictedContainersOnce || forceSandboxRecount {
            permissionProbeTask?.cancel()
            permissionProbeTask = Task { [weak self] in
                let count = await Task.detached(priority: .utility) {
                    PermissionManager.countProtectedSandboxContainers()
                }.value
                guard !Task.isCancelled, let self, !self.hasFullDiskAccess else { return }
                self.restrictedSandboxContainerCount = count
                self.hasCountedRestrictedContainersOnce = true
            }
        }
    }

    /// 切换「标准模式 / 极客与开发模式」，切回标准模式时自动平滑退出极客专属页
    func setExperienceMode(_ mode: WorkspaceExperienceMode) {
        preferences.experienceMode = mode
        if mode == .standard && AppPreferencesStore.isDeveloperOnlySection(selectedSection) {
            selectedSection = .smartCare
        }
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

    /// 支持应用列表键盘 ↑/↓ 导航：按当前可见排序列表边界钳制切换选中应用
    @discardableResult
    func selectAdjacentApp(offset: Int) -> InstalledApp? {
        guard !displayedApps.isEmpty else { return nil }
        let targetIndex: Int
        if let currentID = selectedAppID,
           let idx = displayedApps.firstIndex(where: { $0.id == currentID }) {
            targetIndex = min(max(0, idx + offset), displayedApps.count - 1)
        } else {
            targetIndex = offset >= 0 ? 0 : (displayedApps.count - 1)
        }
        let targetApp = displayedApps[targetIndex]
        selectApp(targetApp)
        return targetApp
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

    /// 应用一键重置模式（Reset App）：保留 .app 本体不卸载，统一仅勾选纯缓存、偏好设置、日志与临时状态，绝不自动勾选 Application Support / Containers 用户数据目录
    func setResetAppConfigAndCacheSelection() {
        let safeResetCategories: Set<LeftoverCategory> = [
            .caches, .preferences, .savedState, .logsAndCrash, .httpWebKit
        ]
        var updated = currentAppLeftovers
        for idx in updated.indices {
            let item = updated[idx]
            let isConfident = (item.confidence == .exact || item.confidence == .high)
            updated[idx].isSelected = isConfident && safeResetCategories.contains(item.category)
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
        let includesBundle = selectedItems.contains { $0.category == .appBundle }
        let opType = includesBundle ? "应用连根卸载" : "清理所选缓存与配置（保留本体）"
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: selectedItems,
                targetName: appName,
                bundleIdentifier: bundleID,
                operationType: opType
            )
        }.value

        isExecutingCleanup = false
        historyStore.reload()
        presentCleanupOutcome(outcome, titlePrefix: includesBundle ? "「\(appName)」卸载清理完成" : "「\(appName)」缓存与配置清理完成（本体已保留）")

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
        historyStore.reload()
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
        historyStore.reload()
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
        historyStore.reload()
        presentCleanupOutcome(outcome, titlePrefix: "日常缓存与垃圾已安全移入废纸篓")

        // 增量剔除已移入废纸篓的日常垃圾项，免全盘重扫闪烁
        let trashedPaths = Set((outcome.record?.entries ?? []).map(\.originalPath))
        if !trashedPaths.isEmpty {
            systemJunkItems.removeAll { trashedPaths.contains($0.path) }
        }
    }

    // MARK: - 模块 1.6：磁盘空间透视雷达转发接口（状态已抽离至独立 SpaceLensStore）

    func runSpaceLensScan() async {
        await spaceLensStore.runScan()
    }

    func stepUpSpaceLensParent() {
        spaceLensStore.stepUpParent()
    }

    // MARK: - 模块 0：一键安全体检控制流

    func cancelSmartCareScan() {
        smartCareCancelBox.cancel()
        smartCareScanGen = UUID()
        isScanningSmartCare = false
    }

    func runSmartCareScan() async {
        smartCareCancelBox.cancel()
        let cancelBox = ScanCancellationToken()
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
        historyStore.reload()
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
                await universalThinningStore.runUniversalBinaryScan()
            case .systemJunk:
                await runSystemJunkScan()
            case .spaceLens:
                await runSpaceLensScan()
            case .largeAndDuplicates:
                await largeDuplicateStore.runLargeAndDuplicatesScan()
            case .developerCaches:
                await devCleanerStore.refreshActiveTab()
            case .orphans:
                await runOrphanScan()
            case .systemToolbox:
                await scanLocalTimeMachineSnapshots()
                diskMonitor.refreshAsync()
            case .daemonsAndReceipts:
                await daemonAndReceiptStore.runSystemServicesScan()
            case .trashMonitor:
                diskMonitor.refreshAsync()
                memoryMonitor.refreshAsync(includeTopProcesses: true)
                cpuMonitor.refreshAsync(includeTopProcesses: true)
            case .safetyAudit:
                await runSafetySelfAudit()
            case .history:
                historyStore.reload()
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
        universalThinningStore.removeCandidate(id: app.id)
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

    /// 从悬浮 Toast 直接一键撤销最近一次清理批次，并在当前模块自动刷新视图状态
    func undoCleanupFromToast(recordID: UUID) async {
        await historyStore.restoreEntireHistoryBatch(recordID: recordID)
        if selectedSection == .smartCare && hasScannedSmartCareOnce {
            await runSmartCareScan()
        } else if selectedSection == .systemJunk && hasScannedSystemJunkOnce {
            await runSystemJunkScan()
        }
    }

    private func presentCleanupOutcome(_ outcome: CleanupExecutionResult, titlePrefix: String) {
        diskMonitor.refreshAsync()
        let undoID = outcome.succeededCount > 0 ? outcome.record?.id : nil
        if outcome.failedItems.isEmpty {
            statusBanner = StatusBanner(
                isWarning: false,
                title: titlePrefix,
                detail: "已将 \(outcome.succeededCount) 项安全移入废纸篓（预计可腾出 \(ByteFormatter.string(from: outcome.freedBytes))）。可直接点击「一键撤销」原位放回，或确认无误后清空废纸篓。",
                undoRecordID: undoID
            )
        } else {
            let firstErr = outcome.failedItems.first?.reason ?? "部分项目未授权"
            statusBanner = StatusBanner(
                isWarning: true,
                title: "\(titlePrefix)（成功 \(outcome.succeededCount) 项，跳过 \(outcome.failedItems.count) 项）",
                detail: "已移入废纸篓 \(ByteFormatter.string(from: outcome.freedBytes))；跳过原因：\(firstErr)",
                undoRecordID: undoID
            )
        }
    }
}


