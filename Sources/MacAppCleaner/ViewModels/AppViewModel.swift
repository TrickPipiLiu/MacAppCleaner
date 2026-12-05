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

@MainActor
final class AppViewModel: ObservableObject {

    static weak var shared: AppViewModel?

    private static let savedProjectRootsKey = "MacAppCleaner.SavedProjectWorkspaceRoots"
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
        didSet { rebuildDisplayedApps() }
    }
    @Published private(set) var displayedApps: [InstalledApp] = []
    @Published private(set) var displayedCombinedBytes: Int64 = 0
    @Published private(set) var displayedLeftoverBytes: Int64 = 0
    @Published private(set) var displayedMaxAppBytes: Int64 = 1
    @Published private(set) var externalAppsCount: Int = 0
    @Published private(set) var appStoreAppsCount: Int = 0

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

    private var cachedLeftoversByAppID: [String: [LeftoverItem]] = [:]
    private var sharedLeftoverSnapshot: LeftoverEnvironmentSnapshot?
    private var appScanGeneration = UUID()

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

    // 模块 2A：开发者全局工具与包管理缓存
    @Published var devSubTab: DevModuleSubTab = .globalCaches
    @Published var devCacheItems: [DevCacheItem] = []
    @Published var protectedJetBrainsNotes: [String] = []
    @Published var isScanningDevCaches: Bool = false
    @Published var hasScannedDevCachesOnce: Bool = false
    @Published var devCacheEcosystemFilter: DevCacheEcosystem? = nil

    // 模块 2B：闲置开发项目构建产物扫描
    @Published var projectScanRoots: [URL] = []
    @Published var staleDaysThreshold: StaleDaysThreshold = .days30
    @Published var projectArtifactGroups: [ProjectArtifactGroup] = []
    @Published var isScanningProjectArtifacts: Bool = false
    @Published var hasScannedProjectArtifactsOnce: Bool = false
    @Published var projectArtifactKindFilter: ProjectArtifactKind? = nil
    @Published var projectSearchQuery: String = ""

    // 模块 2C：iOS Simulator 闲置模拟器与 Docker 空间引导
    @Published var simDockerSnapshot: SimulatorAndDockerSnapshot? = nil
    @Published var isScanningSimDocker: Bool = false
    @Published var isRunningDockerPrune: Bool = false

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

    // 模块 6：可视化安全边界自检与自定义路径探测器
    @Published var safetyAuditReport: SafetyAuditReport? = nil
    @Published var isRunningSafetyAudit: Bool = false
    @Published var customAuditProbePath: String = ""
    @Published var customAuditProbeResult: CustomAuditProbeOutcome? = nil

    // 模块 7：历史记录与全局确认弹窗状态
    @Published var historyRecords: [CleanupRecord] = []
    @Published var isExecutingCleanup: Bool = false
    @Published var isRestoringHistory: Bool = false
    @Published var showClearHistoryConfirm: Bool = false
    @Published var statusBanner: StatusBanner?
    @Published var showAppUninstallConfirm: Bool = false
    @Published var showSystemJunkConfirm: Bool = false
    @Published var showLargeFilesConfirm: Bool = false
    @Published var showDuplicatesConfirm: Bool = false
    @Published var showDevCachesConfirm: Bool = false
    @Published var showProjectArtifactsConfirm: Bool = false
    @Published var showSimulatorTrashConfirm: Bool = false
    @Published var pendingEraseSimulator: SimulatorDeviceEntry? = nil
    @Published var showEraseSimulatorConfirm: Bool = false
    @Published var showDockerPruneConfirm: Bool = false
    @Published var showOrphansConfirm: Bool = false
    @Published var showServicesConfirm: Bool = false
    @Published var isManualTrashScanning: Bool = false

    // 模块 1.6：磁盘空间透视雷达（交互式占比圆环与逐层下钻）
    @Published var spaceLensPreset: SpaceLensPreset = .userHome
    @Published var spaceLensCustomURL: URL? = nil
    @Published var spaceLensRootNode: SpaceLensNode? = nil
    @Published var spaceLensBreadcrumbIDs: [String] = []
    @Published var spaceLensFocusedNodeID: String? = nil
    @Published var isScanningSpaceLens: Bool = false
    @Published var isDrillingSpaceLensSubfolder: Bool = false
    @Published var spaceLensProgressFiles: Int = 0
    @Published var spaceLensProgressBytes: Int64 = 0
    @Published var pendingSpaceLensTrashNode: SpaceLensNode? = nil
    @Published var showSpaceLensTrashConfirm: Bool = false
    private var activeSpaceLensCancelBox: SpaceLensCancelBox? = nil

    // 模块 1.3：通用二进制架构无损瘦身
    @Published var universalCandidates: [UniversalThinCandidateApp] = []
    @Published var universalSingleArchCount: Int = 0
    @Published var universalFilterMode: UniversalThinFilterMode = .all
    @Published var universalSearchQuery: String = ""
    @Published var backupBeforeUniversalThin: Bool = true
    @Published var isScanningUniversalApps: Bool = false
    @Published var hasScannedUniversalAppsOnce: Bool = false
    @Published var showUniversalThinConfirm: Bool = false

    // 模块 2D：AI 编辑器多版本旧插件去重与本地大模型巡检
    @Published var aiEditorModelSnapshot: AIEditorAndModelSnapshot? = nil
    @Published var isScanningAIModels: Bool = false
    @Published var hasScannedAIModelsOnce: Bool = false
    @Published var showAIModelsTrashConfirm: Bool = false

    // 模块 8：macOS 实用急救工具箱与 Time Machine 本地隐形快照释放
    @Published var localTMSnapshots: [LocalTimeMachineSnapshot] = []
    @Published var isScanningTMSnapshots: Bool = false
    @Published var hasScannedTMSnapshotsOnce: Bool = false
    @Published var isRunningTMSnapshotCleanup: Bool = false
    @Published var showDeleteTMSnapshotsConfirm: Bool = false
    @Published var showAutoThinTMSnapshotsConfirm: Bool = false
    @Published var runningToolboxAction: SystemMaintenanceActionKind? = nil
    @Published var pendingToolboxAction: SystemMaintenanceActionKind? = nil
    @Published var showToolboxActionConfirm: Bool = false
    @Published var toolboxLastOutcomes: [SystemMaintenanceActionKind: SystemMaintenanceOutcome] = [:]

    let trashWatcher = TrashWatcher()
    let diskMonitor = DiskSpaceMonitor()
    let memoryMonitor = MemoryPressureMonitor()

    init() {
        Self.shared = self
        refreshPermissionState()
        ignoredEntries = UserIgnoreListManager.shared.allEntries()
        historyRecords = CleanerService.loadHistory()
        loadInitialProjectScanRoots()
        loadInitialLargeDupScanRoots()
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

    private func rebuildDisplayedApps() {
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
        let sorted = InstalledApp.sortApps(sourceFiltered, by: appSortOrder)

        var totalCombined: Int64 = 0
        var totalLeftover: Int64 = 0
        var maxCombined: Int64 = 1
        for app in sorted {
            let comb = app.combinedTotalBytes
            totalCombined += comb
            totalLeftover += (app.leftoverSizeBytes ?? 0)
            if comb > maxCombined {
                maxCombined = comb
            }
        }

        displayedApps = sorted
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

        let chunkSize = 16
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
                        group.addTask {
                            let fullItems = LeftoverScanner.scanLeftovers(
                                for: app,
                                includeAppBundleItself: true,
                                otherInstalledApps: allSnapshot,
                                snapshot: snapshot
                            )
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
            installedApps = updatedApps
            combinedSizeCalculatedCount += batchResults.count
            startIndex = endIndex
        }

        isCalculatingCombinedSizes = false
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
            installedApps = updated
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
        await CleanerService.terminateRunningAppIfNeeded(app)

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
        await loadInstalledApps()
    }

    // MARK: - 模块 2A：开发者全局工具与包管理缓存

    var filteredDevCacheItems: [DevCacheItem] {
        guard let eco = devCacheEcosystemFilter else { return devCacheItems }
        return devCacheItems.filter { $0.ecosystem == eco }
    }

    func totalBytes(for ecosystem: DevCacheEcosystem) -> Int64 {
        devCacheItems
            .filter { $0.ecosystem == ecosystem }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    func runDevCachesScan() async {
        guard !isScanningDevCaches else { return }
        isScanningDevCaches = true

        let runningIDs: Set<String> = Set(
            NSWorkspace.shared.runningApplications
                .compactMap { $0.bundleIdentifier?.lowercased() }
        )

        let report = await Task.detached(priority: .userInitiated) {
            DevCacheScanner.scanAllDeveloperCaches(runningBundleIDs: runningIDs)
        }.value

        devCacheItems = report.items
        protectedJetBrainsNotes = report.protectedJetBrainsConfigs
        hasScannedDevCachesOnce = true
        isScanningDevCaches = false
    }

    func toggleDevCacheSelection(id: String) {
        guard let idx = devCacheItems.firstIndex(where: { $0.id == id }) else { return }
        devCacheItems[idx].isSelected.toggle()
    }

    func selectSafeDevCachesOnly() {
        var updated = devCacheItems
        for idx in updated.indices {
            let item = updated[idx]
            updated[idx].isSelected = (item.safetyTier == .safeReclaim && !item.isHostToolRunning)
        }
        devCacheItems = updated
    }

    func deselectAllDevCaches() {
        var updated = devCacheItems
        for idx in updated.indices {
            updated[idx].isSelected = false
        }
        devCacheItems = updated
    }

    func executeSelectedDevCachesCleanup() async {
        let chosen = devCacheItems.filter(\.isSelected)
        guard !chosen.isEmpty else { return }

        let mappedItems: [LeftoverItem] = chosen.map { devItem in
            LeftoverItem(
                id: devItem.id,
                url: devItem.url,
                category: .developerCache,
                confidence: devItem.safetyTier == .safeReclaim ? .exact : .high,
                matchReason: "\(devItem.ecosystem.rawValue) · \(devItem.title)",
                sizeBytes: devItem.sizeBytes,
                requiresAdmin: SafetyGuard.requiresAdminToModify(devItem.url),
                isSelected: true
            )
        }

        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: mappedItems,
                targetName: "开发者缓存清理 (\(chosen.count) 项)",
                bundleIdentifier: nil,
                operationType: "开发者缓存清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "开发者缓存已安全移入废纸篓")
        await runDevCachesScan()
    }

    // MARK: - 模块 2B：闲置开发项目构建产物扫描

    private func loadInitialProjectScanRoots() {
        if let saved = UserDefaults.standard.stringArray(forKey: Self.savedProjectRootsKey), !saved.isEmpty {
            let valid = saved
                .map { URL(fileURLWithPath: $0).standardizedFileURL }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            if !valid.isEmpty {
                projectScanRoots = valid
                return
            }
        }
        projectScanRoots = ProjectArtifactScanner.defaultDetectedWorkspaceDirectories()
        persistProjectScanRoots()
    }

    private func persistProjectScanRoots() {
        let paths = projectScanRoots.map(\.path)
        UserDefaults.standard.set(paths, forKey: Self.savedProjectRootsKey)
    }

    func addWorkspaceFolderViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择要扫描闲置构建产物的代码工作区根目录"
        panel.prompt = "添加工作区目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false

        if panel.runModal() == .OK {
            var added = false
            var rejectedReasons: [String] = []
            for url in panel.urls {
                let std = url.standardizedFileURL
                if let rejectReason = ProjectArtifactScanner.validateSafeWorkspaceRoot(std) {
                    rejectedReasons.append("\(std.path)：\(rejectReason)")
                    continue
                }
                if !projectScanRoots.contains(where: { $0.standardizedFileURL.path == std.path }) {
                    projectScanRoots.append(std)
                    added = true
                }
            }
            if !rejectedReasons.isEmpty {
                statusBanner = StatusBanner(
                    isWarning: true,
                    title: "已自动拦截越界的扫描根目录",
                    detail: rejectedReasons.first ?? ""
                )
            }
            if added {
                persistProjectScanRoots()
                Task { await runProjectArtifactsScan() }
            }
        }
    }

    func removeWorkspaceFolder(_ url: URL) {
        projectScanRoots.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
        persistProjectScanRoots()
        Task { await runProjectArtifactsScan() }
    }

    var filteredProjectArtifactGroups: [ProjectArtifactGroup] {
        let q = projectSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projectArtifactGroups.compactMap { group in
            var filteredItems = group.items
            if let kindFilter = projectArtifactKindFilter {
                filteredItems = filteredItems.filter { $0.kind == kindFilter }
            }
            if !q.isEmpty {
                let groupMatches = group.projectName.lowercased().contains(q)
                    || group.projectRootURL.path.lowercased().contains(q)
                if !groupMatches {
                    filteredItems = filteredItems.filter { $0.relativePath.lowercased().contains(q) }
                }
            }
            guard !filteredItems.isEmpty else { return nil }
            var copy = group
            copy.items = filteredItems
            return copy
        }
    }

    func totalProjectArtifactBytes(for kind: ProjectArtifactKind) -> Int64 {
        projectArtifactGroups
            .flatMap(\.items)
            .filter { $0.kind == kind }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    func runProjectArtifactsScan() async {
        guard !isScanningProjectArtifacts else { return }
        isScanningProjectArtifacts = true
        let rootsSnapshot = projectScanRoots
        let minDays = staleDaysThreshold.rawValue

        let scanned = await Task.detached(priority: .userInitiated) {
            ProjectArtifactScanner.scanWorkspaces(roots: rootsSnapshot, minimumIdleDays: minDays)
        }.value

        projectArtifactGroups = scanned
        hasScannedProjectArtifactsOnce = true
        isScanningProjectArtifacts = false
    }

    func toggleProjectArtifactItem(groupID: String, itemID: String) {
        guard let gIdx = projectArtifactGroups.firstIndex(where: { $0.id == groupID }),
              let iIdx = projectArtifactGroups[gIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        projectArtifactGroups[gIdx].items[iIdx].isSelected.toggle()
    }

    func setProjectGroupSelection(groupID: String, selected: Bool) {
        guard let gIdx = projectArtifactGroups.firstIndex(where: { $0.id == groupID }) else { return }
        var updated = projectArtifactGroups
        for iIdx in updated[gIdx].items.indices {
            updated[gIdx].items[iIdx].isSelected = selected
        }
        projectArtifactGroups = updated
    }

    func selectIdleProjectsOnly() {
        let effectiveDays = max(staleDaysThreshold.rawValue, 30)
        var updated = projectArtifactGroups
        for gIdx in updated.indices {
            let grp = updated[gIdx]
            let shouldSelect = !grp.isSelfCleanerRepo && grp.idleDays >= effectiveDays
            for iIdx in updated[gIdx].items.indices {
                updated[gIdx].items[iIdx].isSelected = shouldSelect
            }
        }
        projectArtifactGroups = updated
    }

    func deselectAllProjectArtifacts() {
        var updated = projectArtifactGroups
        for gIdx in updated.indices {
            for iIdx in updated[gIdx].items.indices {
                updated[gIdx].items[iIdx].isSelected = false
            }
        }
        projectArtifactGroups = updated
    }

    func executeSelectedProjectArtifactsCleanup() async {
        let chosen = projectArtifactGroups.flatMap(\.items).filter(\.isSelected)
        guard !chosen.isEmpty else { return }

        let mapped: [LeftoverItem] = chosen.map { art in
            LeftoverItem(
                id: art.id,
                url: art.url,
                category: .projectBuildArtifact,
                confidence: .exact,
                matchReason: "\(art.kind.rawValue) · \(art.markerProof)",
                sizeBytes: art.sizeBytes,
                requiresAdmin: SafetyGuard.requiresAdminToModify(art.url),
                isSelected: true
            )
        }

        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: mapped,
                targetName: "闲置项目构建产物瘦身 (\(chosen.count) 个目录)",
                bundleIdentifier: nil,
                operationType: "闲置项目产物清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "闲置项目构建产物已安全移入废纸篓")
        await runProjectArtifactsScan()
    }

    // MARK: - 模块 2C：iOS Simulator 闲置模拟器与 Docker 磁盘引导

    func runSimulatorsAndDockerScan() async {
        guard !isScanningSimDocker else { return }
        isScanningSimDocker = true
        let snap = await Task.detached(priority: .userInitiated) {
            SimulatorAndDockerInspector.inspectAll()
        }.value
        simDockerSnapshot = snap
        isScanningSimDocker = false
    }

    func toggleSimulatorSelection(udid: String) {
        guard var snap = simDockerSnapshot,
              let idx = snap.simulators.firstIndex(where: { $0.udid == udid }),
              !snap.simulators[idx].isBooted else { return }
        snap.simulators[idx].isSelected.toggle()
        simDockerSnapshot = snap
    }

    func toggleSimulatorDyldCacheSelection() {
        guard var snap = simDockerSnapshot else { return }
        if snap.simulators.contains(where: \.isBooted) { return }
        snap.selectSimulatorCaches.toggle()
        simDockerSnapshot = snap
    }

    func deleteUnavailableSimulatorsViaSimctl() async {
        isExecutingCleanup = true
        let res = await Task.detached(priority: .userInitiated) {
            SimulatorAndDockerInspector.deleteUnavailableSimulatorsViaCLI()
        }.value
        isExecutingCleanup = false
        statusBanner = StatusBanner(
            isWarning: !res.succeeded,
            title: res.succeeded ? "已执行淘汰模拟器清理" : "simctl 调用提示",
            detail: res.message
        )
        await runSimulatorsAndDockerScan()
    }

    func requestEraseSingleSimulator(_ device: SimulatorDeviceEntry) {
        guard !device.isBooted else { return }
        pendingEraseSimulator = device
        showEraseSimulatorConfirm = true
    }

    func confirmErasePendingSimulator() async {
        guard let target = pendingEraseSimulator else { return }
        pendingEraseSimulator = nil
        await eraseSingleSimulator(device: target)
    }

    func eraseSingleSimulator(device: SimulatorDeviceEntry) async {
        guard !device.isBooted else { return }
        isExecutingCleanup = true
        let udid = device.udid
        let name = device.name
        let res = await Task.detached(priority: .userInitiated) {
            SimulatorAndDockerInspector.eraseSimulatorDeviceViaCLI(udid: udid)
        }.value
        isExecutingCleanup = false
        statusBanner = StatusBanner(
            isWarning: !res.succeeded,
            title: res.succeeded ? "已重置「\(name)」" : "重置模拟器失败",
            detail: res.message
        )
        await runSimulatorsAndDockerScan()
    }

    func executeSelectedSimulatorsMoveToTrash() async {
        guard let snap = simDockerSnapshot else { return }
        var items: [LeftoverItem] = []

        if snap.selectSimulatorCaches, let cacheURL = snap.simulatorCachesURL {
            items.append(
                LeftoverItem(
                    id: cacheURL.standardizedFileURL.path,
                    url: cacheURL,
                    category: .simulatorData,
                    confidence: .exact,
                    matchReason: "CoreSimulator dyld 共享缓存",
                    sizeBytes: snap.simulatorCachesBytes,
                    requiresAdmin: false,
                    isSelected: true
                )
            )
        }

        for sim in snap.simulators where sim.isSelected && !sim.isBooted {
            items.append(
                LeftoverItem(
                    id: sim.directoryURL.standardizedFileURL.path,
                    url: sim.directoryURL,
                    category: .simulatorData,
                    confidence: .exact,
                    matchReason: "闲置模拟器 \(sim.name) (\(sim.runtimeDisplayName))",
                    sizeBytes: sim.sizeBytes,
                    requiresAdmin: false,
                    isSelected: true
                )
            )
        }

        guard !items.isEmpty else { return }
        isExecutingCleanup = true
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: items,
                targetName: "iOS 模拟器闲置实例与缓存 (\(items.count) 项)",
                bundleIdentifier: nil,
                operationType: "模拟器空间清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "模拟器闲置数据已安全移入废纸篓")
        await runSimulatorsAndDockerScan()
    }

    func executeSafeDockerPrune() async {
        guard let bin = simDockerSnapshot?.dockerBinaryPath else { return }
        isRunningDockerPrune = true
        let res = await Task.detached(priority: .userInitiated) {
            SimulatorAndDockerInspector.runSafeDockerDanglingAndBuildCachePrune(dockerBinaryPath: bin)
        }.value
        isRunningDockerPrune = false
        statusBanner = StatusBanner(
            isWarning: !res.succeeded,
            title: res.succeeded ? "Docker 安全瘦身已完成" : "Docker 未响应",
            detail: res.summary
        )
        await runSimulatorsAndDockerScan()
    }

    func copyCommandToClipboard(_ command: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(command, forType: .string)
        statusBanner = StatusBanner(
            isWarning: false,
            title: "已复制「\(label)」命令到剪贴板",
            detail: "命令：\(command)（可在终端直接粘贴执行，已排除 --volumes 确保本地数据库卷安全）"
        )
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

    func runOrphanScan() async {
        guard !isScanningOrphans else { return }
        isScanningOrphans = true
        let groups = await Task.detached(priority: .userInitiated) {
            OrphanScanner.scanOrphans()
        }.value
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
        await runOrphanScan()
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

    // MARK: - 模块 6：可视化安全边界自检与自定义路径探测器

    func runSafetySelfAudit() async {
        guard !isRunningSafetyAudit else { return }
        isRunningSafetyAudit = true
        let report = await Task.detached(priority: .userInitiated) {
            SelfTestRunner.runAuditSuite()
        }.value
        safetyAuditReport = report
        isRunningSafetyAudit = false
    }

    func evaluateCustomProbePath() {
        let trimmed = customAuditProbePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            customAuditProbeResult = nil
            return
        }
        let expanded = NSString(string: trimmed).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        if let reason = SafetyGuard.rejectionReason(for: url) {
            customAuditProbeResult = CustomAuditProbeOutcome(
                isBlocked: true,
                detail: "\(expanded) → \(reason)"
            )
        } else {
            customAuditProbeResult = CustomAuditProbeOutcome(
                isBlocked: false,
                detail: "\(expanded) → 通过正向作用域白名单与黑名单双重校验"
            )
        }
    }

    func pickCustomProbePathViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择任意文件或文件夹测试 SafetyGuard 防越界判定（纯只读不修改）"
        panel.prompt = "测试此路径"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            customAuditProbePath = url.path
            evaluateCustomProbePath()
        }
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
        await runSystemJunkScan()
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

    func runLargeAndDuplicatesScan() async {
        guard !isScanningLargeDup else { return }
        isScanningLargeDup = true
        let rootsSnapshot = largeDupScanRoots
        let thresholdBytes = largeFileThreshold.rawValue

        let report = await Task.detached(priority: .userInitiated) {
            LargeAndDuplicateScanner.scan(
                roots: rootsSnapshot,
                largeFileThresholdBytes: thresholdBytes
            )
        }.value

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
        await performHistoryRestore(recordID: recordID, targetEntries: [entry], label: URL(fileURLWithPath: entry.originalPath).lastPathComponent)
    }

    func restoreEntireHistoryBatch(recordID: UUID) async {
        guard !isRestoringHistory,
              let record = historyRecords.first(where: { $0.id == recordID }) else {
            return
        }
        let pending = record.entries.filter { $0.restoredAt == nil }
        guard !pending.isEmpty else { return }
        await performHistoryRestore(recordID: recordID, targetEntries: pending, label: record.targetName)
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

    // MARK: - 模块 1.6：磁盘空间透视雷达控制流

    var spaceLensBreadcrumbNodes: [SpaceLensNode] {
        guard let root = spaceLensRootNode else { return [] }
        var chain: [SpaceLensNode] = [root]
        var cursor = root
        for targetID in spaceLensBreadcrumbIDs.dropFirst() {
            if let next = cursor.children.first(where: { $0.id == targetID }) {
                chain.append(next)
                cursor = next
            } else {
                break
            }
        }
        return chain
    }

    var currentSpaceLensFolder: SpaceLensNode? {
        spaceLensBreadcrumbNodes.last
    }

    var focusedSpaceLensNode: SpaceLensNode? {
        guard let folder = currentSpaceLensFolder else { return nil }
        if let fID = spaceLensFocusedNodeID,
           let matched = folder.children.first(where: { $0.id == fID }) {
            return matched
        }
        return folder
    }

    func selectSpaceLensPreset(_ preset: SpaceLensPreset) {
        if preset == .custom {
            pickSpaceLensCustomFolder()
            return
        }
        spaceLensPreset = preset
        Task {
            await runSpaceLensScan()
        }
    }

    func pickSpaceLensCustomFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择要进行空间占比透视的文件夹"
        panel.prompt = "开始透视分析"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = false

        if panel.runModal() == .OK, let url = panel.url {
            let std = url.standardizedFileURL
            if let rejectReason = SpaceLensScanner.validateScanRoot(std) {
                statusBanner = StatusBanner(
                    isWarning: true,
                    title: "不支持直接透视该系统目录",
                    detail: rejectReason
                )
                return
            }
            spaceLensCustomURL = std
            spaceLensPreset = .custom
            Task {
                await runSpaceLensScan()
            }
        }
    }

    func runSpaceLensScan() async {
        guard let targetURL = spaceLensPreset.resolveURL(customURL: spaceLensCustomURL) else {
            return
        }
        if let rejectReason = SpaceLensScanner.validateScanRoot(targetURL) {
            statusBanner = StatusBanner(
                isWarning: true,
                title: "无法扫描目标路径",
                detail: rejectReason
            )
            return
        }

        activeSpaceLensCancelBox?.cancel()
        let cancelBox = SpaceLensCancelBox()
        activeSpaceLensCancelBox = cancelBox

        isScanningSpaceLens = true
        spaceLensProgressFiles = 0
        spaceLensProgressBytes = 0
        spaceLensFocusedNodeID = nil

        let scannedRoot = await Task.detached(priority: .userInitiated) { [weak self] () -> SpaceLensNode? in
            SpaceLensScanner.scanDirectory(
                at: targetURL,
                maxTreeDepth: 5,
                shouldCancel: { cancelBox.isCancelled },
                progressHandler: { files, bytes in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeSpaceLensCancelBox === cancelBox else { return }
                        self.spaceLensProgressFiles = files
                        self.spaceLensProgressBytes = bytes
                    }
                }
            )
        }.value

        guard activeSpaceLensCancelBox === cancelBox, !cancelBox.isCancelled else {
            return
        }

        if let root = scannedRoot {
            spaceLensRootNode = root
            spaceLensBreadcrumbIDs = [root.id]
            spaceLensFocusedNodeID = root.children.first?.id
        }
        isScanningSpaceLens = false
    }

    func drillIntoSpaceLensNode(_ node: SpaceLensNode) {
        guard node.isNavigableDirectory else {
            spaceLensFocusedNodeID = node.id
            return
        }

        if node.isChildrenLoaded {
            if !spaceLensBreadcrumbIDs.contains(node.id) {
                spaceLensBreadcrumbIDs.append(node.id)
            }
            spaceLensFocusedNodeID = node.children.first?.id
            return
        }

        // 超出初始 5 层预展开深度的深层目录：按需极速扫描后续 4 层并无缝嫁接回主树
        guard !isDrillingSpaceLensSubfolder else { return }
        isDrillingSpaceLensSubfolder = true
        let targetURL = node.url
        let targetID = node.id

        Task {
            let loadedSubtree = await Task.detached(priority: .userInitiated) {
                SpaceLensScanner.scanDirectory(at: targetURL, maxTreeDepth: 4)
            }.value

            isDrillingSpaceLensSubfolder = false
            if let loaded = loadedSubtree, let currentRoot = spaceLensRootNode {
                spaceLensRootNode = SpaceLensScanner.graftingLoadedSubtree(loaded, into: currentRoot)
                if !spaceLensBreadcrumbIDs.contains(targetID) {
                    spaceLensBreadcrumbIDs.append(targetID)
                }
                spaceLensFocusedNodeID = loaded.children.first?.id
            }
        }
    }

    func navigateSpaceLensBreadcrumb(toIndex index: Int) {
        guard index >= 0, index < spaceLensBreadcrumbIDs.count else { return }
        spaceLensBreadcrumbIDs = Array(spaceLensBreadcrumbIDs.prefix(index + 1))
        spaceLensFocusedNodeID = currentSpaceLensFolder?.children.first?.id
    }

    func stepUpSpaceLensParent() {
        guard spaceLensBreadcrumbIDs.count > 1 else { return }
        let exitedID = spaceLensBreadcrumbIDs.removeLast()
        spaceLensFocusedNodeID = exitedID
    }

    func requestTrashSpaceLensNode(_ node: SpaceLensNode) {
        let eligibility = SpaceLensScanner.trashEligibility(for: node)
        guard eligibility.canTrash else {
            statusBanner = StatusBanner(
                isWarning: true,
                title: "已启用防误删锁定保护",
                detail: eligibility.explanation
            )
            return
        }
        pendingSpaceLensTrashNode = node
        showSpaceLensTrashConfirm = true
    }

    func executeSpaceLensNodeTrash() async {
        guard let target = pendingSpaceLensTrashNode else { return }
        pendingSpaceLensTrashNode = nil
        isExecutingCleanup = true

        let outcome = await Task.detached(priority: .userInitiated) {
            SpaceLensScanner.moveSpaceLensNodeToTrash(target)
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()

        if outcome.succeededCount > 0, let root = spaceLensRootNode {
            let updated = SpaceLensScanner.removingTrashedNode(targetID: target.id, from: root)
            spaceLensRootNode = updated.updatedRoot
            if spaceLensFocusedNodeID == target.id {
                spaceLensFocusedNodeID = currentSpaceLensFolder?.children.first?.id
            }
        }

        presentCleanupOutcome(outcome, titlePrefix: "已将「\(target.name)」安全移入废纸篓")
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
        for cand in chosen where cand.isRunning {
            await CleanerService.terminateRunningAppIfNeeded(cand.app)
        }

        // 面向普通用户 100% 强制开启 APFS 零拷贝原版废纸篓备份，杜绝无备份直接覆盖风险
        backupBeforeUniversalThin = true
        let outcome = await Task.detached(priority: .userInitiated) {
            UniversalBinaryScanner.executeThinning(
                candidates: chosen,
                backupOriginalAppToTrash: true
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        diskMonitor.refreshAsync()

        if outcome.failedItems.isEmpty {
            statusBanner = StatusBanner(
                isWarning: false,
                title: "已完成 \(outcome.succeededCount) 款应用无损架构瘦身（缩减 \(ByteFormatter.string(from: outcome.freedBytes))）",
                detail: "原版应用已通过 APFS 零拷贝备份至废纸篓（请先启动软件确认正常再清空废纸篓释放空间，也可随时在「清理审计日志」一键放回原处）。"
            )
        } else {
            let firstErr = outcome.failedItems.first?.reason ?? "部分应用未授权"
            statusBanner = StatusBanner(
                isWarning: true,
                title: "架构瘦身完成 \(outcome.succeededCount) 款（跳过 \(outcome.failedItems.count) 款）",
                detail: "累计缩减 \(ByteFormatter.string(from: outcome.freedBytes))；原因：\(firstErr)"
            )
        }

        await runUniversalBinaryScan()
        await loadInstalledApps()
    }

    // MARK: - 模块 2D：AI 编辑器冗余旧插件与本地大模型巡检控制流

    func runAIEditorAndModelsScan() async {
        guard !isScanningAIModels else { return }
        isScanningAIModels = true

        let runIDs = Set(
            NSWorkspace.shared.runningApplications
                .compactMap { $0.bundleIdentifier?.lowercased() }
        )

        let snap = await Task.detached(priority: .userInitiated) {
            AIEditorAndModelScanner.scanAll(runningBundleIDs: runIDs)
        }.value

        aiEditorModelSnapshot = snap
        hasScannedAIModelsOnce = true
        isScanningAIModels = false
    }

    func toggleAIEditorItemSelection(id: String) {
        guard var snap = aiEditorModelSnapshot,
              let idx = snap.editorItems.firstIndex(where: { $0.id == id }) else { return }
        snap.editorItems[idx].isSelected.toggle()
        aiEditorModelSnapshot = snap
    }

    func toggleLocalAIModelSelection(id: String) {
        guard var snap = aiEditorModelSnapshot,
              let idx = snap.modelEntries.firstIndex(where: { $0.id == id }) else { return }
        snap.modelEntries[idx].isSelected.toggle()
        aiEditorModelSnapshot = snap
    }

    func selectSafeAIItemsOnly() {
        guard var snap = aiEditorModelSnapshot else { return }
        for idx in snap.editorItems.indices {
            snap.editorItems[idx].isSelected = !snap.editorItems[idx].isEditorRunning
        }
        for idx in snap.modelEntries.indices {
            snap.modelEntries[idx].isSelected = snap.modelEntries[idx].isOrphanPartialBlob
        }
        aiEditorModelSnapshot = snap
    }

    func deselectAllAIItems() {
        guard var snap = aiEditorModelSnapshot else { return }
        for idx in snap.editorItems.indices {
            snap.editorItems[idx].isSelected = false
        }
        for idx in snap.modelEntries.indices {
            snap.modelEntries[idx].isSelected = false
        }
        aiEditorModelSnapshot = snap
    }

    func executeSelectedAIItemsCleanup() async {
        guard let snap = aiEditorModelSnapshot else { return }
        let itemsToTrash = AIEditorAndModelScanner.resolveSafeTrashItems(from: snap)
        guard !itemsToTrash.isEmpty else { return }

        isExecutingCleanup = true
        let count = itemsToTrash.count
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: itemsToTrash,
                targetName: "AI 编辑器旧插件与本地模型清理 (\(count) 项)",
                bundleIdentifier: nil,
                operationType: "AI 插件与大模型清理"
            )
        }.value

        isExecutingCleanup = false
        historyRecords = CleanerService.loadHistory()
        presentCleanupOutcome(outcome, titlePrefix: "AI 旧插件与模型文件已安全移入废纸篓")
        await runAIEditorAndModelsScan()
    }

    // MARK: - 模块 0：一键安全体检控制流

    func runSmartCareScan() async {
        guard !isScanningSmartCare else { return }
        isScanningSmartCare = true

        let runningApps = NSWorkspace.shared.runningApplications
        let runIDs = Set(runningApps.compactMap { $0.bundleIdentifier?.lowercased() })
        let runNames = Set(runningApps.compactMap { $0.localizedName?.lowercased() })

        let report = await Task.detached(priority: .userInitiated) {
            SmartCareScanner.runScan(
                runningBundleIDs: runIDs,
                runningAppNames: runNames,
                includeGlobalDevAndOrphans: true
            )
        }.value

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
                switch devSubTab {
                case .globalCaches:
                    await runDevCachesScan()
                case .projectArtifacts:
                    await runProjectArtifactsScan()
                case .simulatorsAndDocker:
                    await runSimulatorsAndDockerScan()
                case .aiEditorsAndModels:
                    await runAIEditorAndModelsScan()
                }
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
        devCacheItems.removeAll { $0.id == item.id }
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

    // MARK: - 模块 8：macOS 实用急救工具箱与本地快照释放控制流

    func scanLocalTimeMachineSnapshots() async {
        guard !isScanningTMSnapshots else { return }
        isScanningTMSnapshots = true
        let snapshots = await Task.detached(priority: .userInitiated) {
            SystemMaintenanceService.listLocalSnapshots()
        }.value
        localTMSnapshots = snapshots
        hasScannedTMSnapshotsOnce = true
        isScanningTMSnapshots = false
        diskMonitor.refreshAsync()
    }

    func toggleTMSnapshotSelection(id: String) {
        guard let idx = localTMSnapshots.firstIndex(where: { $0.id == id }) else { return }
        localTMSnapshots[idx].isSelected.toggle()
    }

    func setAllTMSnapshotsSelection(_ selected: Bool) {
        var updated = localTMSnapshots
        for idx in updated.indices {
            updated[idx].isSelected = selected
        }
        localTMSnapshots = updated
    }

    func executeDeleteSelectedTMSnapshots() async {
        let stamps = localTMSnapshots.filter(\.isSelected).map(\.dateStamp)
        guard !stamps.isEmpty, !isRunningTMSnapshotCleanup else { return }
        isRunningTMSnapshotCleanup = true

        let outcome = await Task.detached(priority: .userInitiated) {
            SystemMaintenanceService.deleteLocalSnapshots(dateStamps: stamps, allowAdminPrompt: true)
        }.value

        isRunningTMSnapshotCleanup = false
        statusBanner = StatusBanner(
            isWarning: !outcome.succeeded,
            title: outcome.succeeded ? "已完成本机临时快照释放" : "本地快照释放提示",
            detail: outcome.summary
        )
        await scanLocalTimeMachineSnapshots()
    }

    func executeAutoThinTMSnapshots() async {
        guard !isRunningTMSnapshotCleanup else { return }
        isRunningTMSnapshotCleanup = true

        let outcome = await Task.detached(priority: .userInitiated) {
            SystemMaintenanceService.thinLocalSnapshotsAutomatically(allowAdminPrompt: true)
        }.value

        isRunningTMSnapshotCleanup = false
        statusBanner = StatusBanner(
            isWarning: !outcome.succeeded,
            title: outcome.succeeded ? "已执行启动盘快照温和瘦身" : "快照瘦身提示",
            detail: outcome.summary
        )
        await scanLocalTimeMachineSnapshots()
    }

    func triggerToolboxAction(_ kind: SystemMaintenanceActionKind) {
        guard runningToolboxAction == nil else { return }
        if kind.requiresGentleConfirmation {
            pendingToolboxAction = kind
            showToolboxActionConfirm = true
        } else {
            Task {
                await performToolboxAction(kind)
            }
        }
    }

    func confirmPendingToolboxAction() async {
        guard let kind = pendingToolboxAction else { return }
        pendingToolboxAction = nil
        await performToolboxAction(kind)
    }

    private func performToolboxAction(_ kind: SystemMaintenanceActionKind) async {
        guard runningToolboxAction == nil else { return }
        runningToolboxAction = kind

        let outcome: SystemMaintenanceOutcome
        if kind == .scrubSensitiveClipboard || kind == .gentleRestartDesktop {
            outcome = SystemMaintenanceService.executeMaintenanceAction(kind)
        } else {
            outcome = await Task.detached(priority: .userInitiated) {
                SystemMaintenanceService.executeMaintenanceAction(kind)
            }.value
        }

        runningToolboxAction = nil
        toolboxLastOutcomes[kind] = outcome
        statusBanner = StatusBanner(
            isWarning: !outcome.succeeded,
            title: outcome.succeeded ? "已完成「\(kind.rawValue)」" : "执行提示：\(kind.rawValue)",
            detail: outcome.summary
        )
    }

    // MARK: - 通用结果横幅提示

    private func presentCleanupOutcome(_ outcome: CleanupExecutionResult, titlePrefix: String) {
        diskMonitor.refreshAsync()
        if outcome.failedItems.isEmpty {
            statusBanner = StatusBanner(
                isWarning: false,
                title: titlePrefix,
                detail: "已将 \(outcome.succeededCount) 项安全移入废纸篓，释放 \(ByteFormatter.string(from: outcome.freedBytes)) 空间（可在「清理审计日志」一键放回原处）。"
            )
        } else {
            let firstErr = outcome.failedItems.first?.reason ?? "部分项目未授权"
            statusBanner = StatusBanner(
                isWarning: true,
                title: "\(titlePrefix)（成功 \(outcome.succeededCount) 项，跳过 \(outcome.failedItems.count) 项）",
                detail: "释放 \(ByteFormatter.string(from: outcome.freedBytes))；原因提示：\(firstErr)"
            )
        }
    }
}

private final class SpaceLensCancelBox: @unchecked Sendable {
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
