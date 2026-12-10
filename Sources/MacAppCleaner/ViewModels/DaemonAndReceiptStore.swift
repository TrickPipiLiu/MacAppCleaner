import Foundation

/// 独立领域 Store：模块 4 后台守护进程（LaunchDaemons/Agents/Helpers）与 .pkg 安装收据管理
@MainActor
final class DaemonAndReceiptStore: ObservableObject, CleanupCoordinatedStore {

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
    @Published var showServicesConfirm: Bool = false

    var onStatusBanner: ((StatusBanner) -> Void)?
    var onCleanupExecutingChanged: ((Bool) -> Void)?
    var onCleanupCompleted: ((CleanupExecutionResult, String) -> Void)?
    var onRefreshDisk: (() -> Void)?
    var installedAppsProvider: (() async -> [InstalledApp])?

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
        let appsSnapshot: [InstalledApp]
        if let provider = installedAppsProvider {
            appsSnapshot = await provider()
        } else {
            appsSnapshot = await Task.detached(priority: .userInitiated) {
                AppScanner.scanInstalledApps()
            }.value
        }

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

        onCleanupExecutingChanged?(true)
        let outcome = await Task.detached(priority: .userInitiated) {
            CleanerService.moveItemsToTrash(
                items: leftoverItems,
                targetName: "后台服务与收据清理 (\(chosen.count) 项)",
                bundleIdentifier: nil,
                operationType: "后台服务与收据清理"
            )
        }.value

        onCleanupExecutingChanged?(false)
        onCleanupCompleted?(outcome, "服务与收据清理完成")
        await runSystemServicesScan()
    }
}
