import Foundation
import AppKit

/// 独立领域 Store：系统急救工具箱（Time Machine 本地隐形快照释放 + 六大无损系统维护）与可视化安全边界自检
@MainActor
final class SystemToolboxStore: ObservableObject {

    // 模块 6：可视化安全边界自检与自定义路径探测器
    @Published var safetyAuditReport: SafetyAuditReport? = nil
    @Published var isRunningSafetyAudit: Bool = false
    @Published var customAuditProbePath: String = ""
    @Published var customAuditProbeResult: CustomAuditProbeOutcome? = nil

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

    var onStatusBanner: ((StatusBanner) -> Void)?
    var onRefreshDisk: (() -> Void)?

    // MARK: - 安全边界自检与自定义路径探测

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

    // MARK: - Time Machine 本地隐形快照与无损急救工具箱

    func scanLocalTimeMachineSnapshots() async {
        guard !isScanningTMSnapshots else { return }
        isScanningTMSnapshots = true
        let snapshots = await Task.detached(priority: .userInitiated) {
            SystemMaintenanceService.listLocalSnapshots()
        }.value
        localTMSnapshots = snapshots
        hasScannedTMSnapshotsOnce = true
        isScanningTMSnapshots = false
        onRefreshDisk?()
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
        onStatusBanner?(StatusBanner(
            isWarning: !outcome.succeeded,
            title: outcome.succeeded ? "已完成本机临时快照释放" : "本地快照释放提示",
            detail: outcome.summary
        ))
        await scanLocalTimeMachineSnapshots()
    }

    func executeAutoThinTMSnapshots() async {
        guard !isRunningTMSnapshotCleanup else { return }
        isRunningTMSnapshotCleanup = true

        let outcome = await Task.detached(priority: .userInitiated) {
            SystemMaintenanceService.thinLocalSnapshotsAutomatically(allowAdminPrompt: true)
        }.value

        isRunningTMSnapshotCleanup = false
        onStatusBanner?(StatusBanner(
            isWarning: !outcome.succeeded,
            title: outcome.succeeded ? "已执行启动盘快照温和瘦身" : "快照瘦身提示",
            detail: outcome.summary
        ))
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
        onStatusBanner?(StatusBanner(
            isWarning: !outcome.succeeded,
            title: outcome.succeeded ? "已完成「\(kind.rawValue)」" : "执行提示：\(kind.rawValue)",
            detail: outcome.summary
        ))
    }
}
