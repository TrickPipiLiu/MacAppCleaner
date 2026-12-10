import Foundation
import AppKit

/// 独立领域 Store：模块 1.3 通用二进制架构无损瘦身（剥离跨芯片冗余切片 + APFS 零拷贝原版备份）
@MainActor
final class UniversalThinningStore: ObservableObject, CleanupCoordinatedStore {

    @Published var universalCandidates: [UniversalThinCandidateApp] = []
    @Published var universalSingleArchCount: Int = 0
    @Published var universalFilterMode: UniversalThinFilterMode = .all
    @Published var universalSearchQuery: String = ""
    @Published var backupBeforeUniversalThin: Bool = true
    @Published var isScanningUniversalApps: Bool = false
    @Published var hasScannedUniversalAppsOnce: Bool = false
    @Published var showUniversalThinConfirm: Bool = false

    var onStatusBanner: ((StatusBanner) -> Void)?
    var onCleanupExecutingChanged: ((Bool) -> Void)?
    var onCleanupCompleted: ((CleanupExecutionResult, String) -> Void)?
    var onRefreshDisk: (() -> Void)?
    var onReloadHistory: (() -> Void)?
    var onReloadInstalledApps: (() async -> Void)?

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

    func removeCandidate(id: String) {
        universalCandidates.removeAll { $0.id == id }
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

        onCleanupExecutingChanged?(true)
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
            onCleanupExecutingChanged?(false)
            let names = skippedRunningNames.joined(separator: "、")
            onStatusBanner?(StatusBanner(
                isWarning: true,
                title: "已暂停架构瘦身（目标应用仍在运行）",
                detail: "\(names) 未响应优雅退出（可能有未保存内容）。已将其切到前台，请先保存并退出后再执行瘦身。"
            ))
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

        onCleanupExecutingChanged?(false)
        onReloadHistory?()
        onRefreshDisk?()

        let skippedCount = outcome.failedItems.count + skippedRunningNames.count
        if skippedCount == 0 {
            onStatusBanner?(StatusBanner(
                isWarning: false,
                title: "已完成 \(outcome.succeededCount) 款应用无损架构瘦身（缩减 \(ByteFormatter.string(from: outcome.freedBytes))）",
                detail: "原版应用已通过 APFS 零拷贝备份至废纸篓（请先启动软件确认正常再清空废纸篓释放空间，也可随时在「清理审计日志」一键放回原处）。"
            ))
        } else {
            let reasonDetail: String
            if !skippedRunningNames.isEmpty {
                reasonDetail = "仍在运行未退出：\(skippedRunningNames.joined(separator: "、"))"
            } else {
                reasonDetail = outcome.failedItems.first?.reason ?? "部分应用未授权"
            }
            onStatusBanner?(StatusBanner(
                isWarning: true,
                title: "架构瘦身完成 \(outcome.succeededCount) 款（跳过 \(skippedCount) 款）",
                detail: "累计缩减 \(ByteFormatter.string(from: outcome.freedBytes))；原因：\(reasonDetail)"
            ))
        }

        await runUniversalBinaryScan()
        await onReloadInstalledApps?()
    }
}
