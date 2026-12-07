import Foundation
import AppKit

/// 独立领域 Store：开发者专清工作台（全局开发缓存 / 闲置项目构建产物 / iOS 模拟器与 Docker / AI 编辑器插件与本地大模型）
@MainActor
final class DevCleanerStore: ObservableObject {

    private static let savedProjectRootsKey = "MacAppCleaner.SavedProjectWorkspaceRoots"

    @Published var devSubTab: DevModuleSubTab = .globalCaches
    @Published var isExecutingCleanup: Bool = false

    // 模块 2A：开发者全局工具与包管理缓存
    @Published var devCacheItems: [DevCacheItem] = []
    @Published var protectedJetBrainsNotes: [String] = []
    @Published var isScanningDevCaches: Bool = false
    @Published var hasScannedDevCachesOnce: Bool = false
    @Published var devCacheEcosystemFilter: DevCacheEcosystem? = nil
    @Published var showDevCachesConfirm: Bool = false

    // 模块 2B：闲置开发项目构建产物扫描
    @Published var projectScanRoots: [URL] = []
    @Published var staleDaysThreshold: StaleDaysThreshold = .days30
    @Published var projectArtifactGroups: [ProjectArtifactGroup] = []
    @Published var isScanningProjectArtifacts: Bool = false
    @Published var hasScannedProjectArtifactsOnce: Bool = false
    @Published var projectArtifactKindFilter: ProjectArtifactKind? = nil
    @Published var projectSearchQuery: String = ""
    @Published var showProjectArtifactsConfirm: Bool = false

    // 模块 2C：iOS Simulator 闲置模拟器与 Docker 空间引导
    @Published var simDockerSnapshot: SimulatorAndDockerSnapshot? = nil
    @Published var isScanningSimDocker: Bool = false
    @Published var isRunningDockerPrune: Bool = false
    @Published var showSimulatorTrashConfirm: Bool = false
    @Published var pendingEraseSimulator: SimulatorDeviceEntry? = nil
    @Published var showEraseSimulatorConfirm: Bool = false
    @Published var showDockerPruneConfirm: Bool = false

    // 模块 2D：AI 编辑器多版本旧插件去重与本地大模型巡检
    @Published var aiEditorModelSnapshot: AIEditorAndModelSnapshot? = nil
    @Published var isScanningAIModels: Bool = false
    @Published var hasScannedAIModelsOnce: Bool = false
    @Published var showAIModelsTrashConfirm: Bool = false

    var onStatusBanner: ((StatusBanner) -> Void)?
    var onCleanupExecutingChanged: ((Bool) -> Void)?
    var onCleanupCompleted: ((CleanupExecutionResult, String) -> Void)?

    init() {
        loadInitialProjectScanRoots()
    }

    private func setExecutingCleanup(_ busy: Bool) {
        isExecutingCleanup = busy
        onCleanupExecutingChanged?(busy)
    }

    func removeDevCacheItem(id: String) {
        devCacheItems.removeAll { $0.id == id }
    }

    func refreshActiveTab() async {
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

        setExecutingCleanup(true)
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: mappedItems,
                targetName: "开发者缓存清理 (\(chosen.count) 项)",
                bundleIdentifier: nil,
                operationType: "开发者缓存清理"
            )
        }.value

        setExecutingCleanup(false)
        onCleanupCompleted?(outcome, "开发者缓存已安全移入废纸篓")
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
                onStatusBanner?(StatusBanner(
                    isWarning: true,
                    title: "已自动拦截越界的扫描根目录",
                    detail: rejectedReasons.first ?? ""
                ))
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

        setExecutingCleanup(true)
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: mapped,
                targetName: "闲置项目构建产物瘦身 (\(chosen.count) 个目录)",
                bundleIdentifier: nil,
                operationType: "闲置项目产物清理"
            )
        }.value

        setExecutingCleanup(false)
        onCleanupCompleted?(outcome, "闲置项目构建产物已安全移入废纸篓")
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
        setExecutingCleanup(true)
        let res = await Task.detached(priority: .userInitiated) {
            SimulatorAndDockerInspector.deleteUnavailableSimulatorsViaCLI()
        }.value
        setExecutingCleanup(false)
        onStatusBanner?(StatusBanner(
            isWarning: !res.succeeded,
            title: res.succeeded ? "已执行淘汰模拟器清理" : "simctl 调用提示",
            detail: res.message
        ))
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
        setExecutingCleanup(true)
        let udid = device.udid
        let name = device.name
        let res = await Task.detached(priority: .userInitiated) {
            SimulatorAndDockerInspector.eraseSimulatorDeviceViaCLI(udid: udid)
        }.value
        setExecutingCleanup(false)
        onStatusBanner?(StatusBanner(
            isWarning: !res.succeeded,
            title: res.succeeded ? "已重置「\(name)」" : "重置模拟器失败",
            detail: res.message
        ))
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
        setExecutingCleanup(true)
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: items,
                targetName: "iOS 模拟器闲置实例与缓存 (\(items.count) 项)",
                bundleIdentifier: nil,
                operationType: "模拟器空间清理"
            )
        }.value

        setExecutingCleanup(false)
        onCleanupCompleted?(outcome, "模拟器闲置数据已安全移入废纸篓")
        await runSimulatorsAndDockerScan()
    }

    func executeSafeDockerPrune() async {
        guard let bin = simDockerSnapshot?.dockerBinaryPath else { return }
        isRunningDockerPrune = true
        let res = await Task.detached(priority: .userInitiated) {
            SimulatorAndDockerInspector.runSafeDockerDanglingAndBuildCachePrune(dockerBinaryPath: bin)
        }.value
        isRunningDockerPrune = false
        onStatusBanner?(StatusBanner(
            isWarning: !res.succeeded,
            title: res.succeeded ? "Docker 安全瘦身已完成" : "Docker 未响应",
            detail: res.summary
        ))
        await runSimulatorsAndDockerScan()
    }

    func copyCommandToClipboard(_ command: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(command, forType: .string)
        onStatusBanner?(StatusBanner(
            isWarning: false,
            title: "已复制「\(label)」命令到剪贴板",
            detail: "命令：\(command)（可在终端直接粘贴执行，已排除 --volumes 确保本地数据库卷安全）"
        ))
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

        setExecutingCleanup(true)
        let count = itemsToTrash.count
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: itemsToTrash,
                targetName: "AI 编辑器旧插件与本地模型清理 (\(count) 项)",
                bundleIdentifier: nil,
                operationType: "AI 插件与大模型清理"
            )
        }.value

        setExecutingCleanup(false)
        onCleanupCompleted?(outcome, "AI 旧插件与模型文件已安全移入废纸篓")
        await runAIEditorAndModelsScan()
    }
}
