import Foundation

/// 独立领域 Store：模块 7 清理审计日志台账与废纸篓「一键放回原处」还原引擎
@MainActor
final class CleanupHistoryStore: ObservableObject, CleanupCoordinatedStore {

    @Published var historyRecords: [CleanupRecord] = []
    @Published var isRestoringHistory: Bool = false
    @Published var showClearHistoryConfirm: Bool = false
    @Published var pendingHighRiskRestore: PendingHighRiskRestoreRequest? = nil

    var onStatusBanner: ((StatusBanner) -> Void)?
    var onCleanupExecutingChanged: ((Bool) -> Void)?
    var onCleanupCompleted: ((CleanupExecutionResult, String) -> Void)?
    var onRefreshDisk: (() -> Void)?
    var onReloadInstalledApps: (() async -> Void)?

    init() {
        reload()
    }

    func reload() {
        historyRecords = CleanerService.loadHistory()
    }

    var totalHistoricalFreedBytes: Int64 {
        historyRecords.reduce(0) { $0 + $1.totalFreedBytes }
    }

    var totalHistoricalEntryCount: Int {
        historyRecords.reduce(0) { $0 + $1.entries.count }
    }

    var totalHistoricalRestoredCount: Int {
        historyRecords.reduce(0) { acc, rec in
            acc + rec.entries.filter { $0.restoredAt != nil }.count
        }
    }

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
        onRefreshDisk?()

        if result.failedItems.isEmpty {
            onStatusBanner?(StatusBanner(
                isWarning: false,
                title: "已将「\(label)」安全放回原处",
                detail: "成功原位恢复 \(result.restoredCount) 项（共 \(ByteFormatter.string(from: result.restoredBytes))）。"
            ))
        } else if result.restoredCount > 0 {
            let firstErr = result.failedItems.first?.reason ?? ""
            onStatusBanner?(StatusBanner(
                isWarning: true,
                title: "「\(label)」已恢复 \(result.restoredCount) 项（跳过 \(result.failedItems.count) 项）",
                detail: "跳过原因：\(firstErr)"
            ))
        } else {
            let firstErr = result.failedItems.first?.reason ?? "文件不在废纸篓中"
            onStatusBanner?(StatusBanner(
                isWarning: true,
                title: "未能原位恢复「\(label)」",
                detail: firstErr
            ))
        }

        if result.restoredAnyAppBundle {
            await onReloadInstalledApps?()
        }
    }

    func clearAllCleanupHistory() {
        CleanerService.clearHistory()
        historyRecords = []
        onStatusBanner?(StatusBanner(
            isWarning: false,
            title: "已清空历史审计记录",
            detail: "仅清除本工具台账列表，系统废纸篓内尚未清倒的文件仍完好保留。"
        ))
    }
}
