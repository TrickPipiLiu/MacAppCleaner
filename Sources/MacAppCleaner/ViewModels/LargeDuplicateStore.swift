import Foundation
import AppKit

/// 独立领域 Store：模块 1.8 大文件雷达与 SHA-256 精确重复文件去重
@MainActor
final class LargeDuplicateStore: ObservableObject, CleanupCoordinatedStore {

    private static let savedLargeDupRootsKey = "MacAppCleaner.SavedLargeDuplicateScanRoots"

    @Published var largeDupSubTab: LargeDuplicateSubTab = .largeFiles
    @Published var largeDupScanRoots: [URL] = []
    @Published var largeFileThreshold: LargeFileThreshold = .mb100
    @Published var largeFileItems: [LargeFileItem] = []
    @Published var duplicateGroups: [DuplicateFileGroup] = []
    @Published var isScanningLargeDup: Bool = false
    @Published var hasScannedLargeDupOnce: Bool = false
    @Published var largeFileCategoryFilter: LargeFileCategory? = nil
    @Published var largeDupSearchQuery: String = ""
    @Published var showLargeFilesConfirm: Bool = false
    @Published var showDuplicatesConfirm: Bool = false

    private var scanGen = UUID()
    private var cancelToken = ScanCancellationToken()

    var onStatusBanner: ((StatusBanner) -> Void)?
    var onCleanupExecutingChanged: ((Bool) -> Void)?
    var onCleanupCompleted: ((CleanupExecutionResult, String) -> Void)?
    var onRefreshDisk: (() -> Void)?

    init() {
        loadInitialScanRoots()
    }

    private func loadInitialScanRoots() {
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
        persistScanRoots()
    }

    private func persistScanRoots() {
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
                onStatusBanner?(StatusBanner(
                    isWarning: true,
                    title: "已拦截受保护的系统或配置目录",
                    detail: rejectedReasons.first ?? ""
                ))
            }
            if added {
                persistScanRoots()
                Task { await runLargeAndDuplicatesScan() }
            }
        }
    }

    func removeLargeDupScanFolder(_ url: URL) {
        largeDupScanRoots.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
        persistScanRoots()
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
        cancelToken.cancel()
        scanGen = UUID()
        isScanningLargeDup = false
    }

    func runLargeAndDuplicatesScan() async {
        cancelToken.cancel()
        let token = ScanCancellationToken()
        cancelToken = token
        let gen = UUID()
        scanGen = gen
        isScanningLargeDup = true
        let rootsSnapshot = largeDupScanRoots
        let thresholdBytes = largeFileThreshold.rawValue

        let report = await Task.detached(priority: .userInitiated) {
            LargeAndDuplicateScanner.scan(
                roots: rootsSnapshot,
                largeFileThresholdBytes: thresholdBytes,
                shouldCancel: { token.isCancelled }
            )
        }.value

        guard scanGen == gen, !token.isCancelled else { return }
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

        onCleanupExecutingChanged?(true)
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveExplicitRegularFilesToTrash(
                entries: payload,
                allowedScanRoots: rootsSnapshot,
                targetName: "大体积文件清理 (\(chosen.count) 个文件)",
                operationType: "大文件清理"
            )
        }.value

        onCleanupExecutingChanged?(false)
        onCleanupCompleted?(outcome, "已选大文件安全移入废纸篓")

        // 增量剔除已移入废纸篓的大文件，避免重复整盘 SHA-256 扫描
        let trashedPaths = Set((outcome.record?.entries ?? []).map(\.originalPath))
        if !trashedPaths.isEmpty {
            largeFileItems.removeAll { trashedPaths.contains($0.path) }
            duplicateGroups = duplicateGroups.compactMap { group -> DuplicateFileGroup? in
                let remaining = group.members.filter { !trashedPaths.contains($0.path) }
                guard remaining.count >= 2 else { return nil }
                var copy = group
                copy.members = remaining
                return copy
            }
        }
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
        onCleanupExecutingChanged?(true)
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveExplicitRegularFilesToTrash(
                entries: payload,
                allowedScanRoots: rootsSnapshot,
                targetName: "重复文件去重 (\(count) 个冗余副本)",
                operationType: "重复文件去重"
            )
        }.value

        onCleanupExecutingChanged?(false)
        onCleanupCompleted?(outcome, "重复文件副本已安全移入废纸篓")

        let trashedPaths = Set((outcome.record?.entries ?? []).map(\.originalPath))
        if !trashedPaths.isEmpty {
            largeFileItems.removeAll { trashedPaths.contains($0.path) }
            duplicateGroups = duplicateGroups.compactMap { group -> DuplicateFileGroup? in
                let remaining = group.members.filter { !trashedPaths.contains($0.path) }
                guard remaining.count >= 2 else { return nil }
                var copy = group
                copy.members = remaining
                return copy
            }
        }
    }
}
