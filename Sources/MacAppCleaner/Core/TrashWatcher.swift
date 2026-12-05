import Foundation
import AppKit
import UserNotifications

/// 捕获到废纸篓新增 .app 时的提醒载荷
struct TrashAppDetectionEvent: Identifiable {
    let id = UUID()
    let detectedAt: Date
    let trashedApp: InstalledApp
    var leftovers: [LeftoverItem]

    var totalLeftoverBytes: Int64 {
        leftovers.reduce(0) { $0 + $1.sizeBytes }
    }
}

/// 实时监听 ~/.Trash 目录：当用户把应用拖进废纸篓时，自动识别关联残留并唤醒窗口弹窗提醒清理
@MainActor
final class TrashWatcher: ObservableObject {

    @Published var isMonitoring: Bool = false
    @Published var activeAlertEvent: TrashAppDetectionEvent?
    @Published var recentDetections: [TrashAppDetectionEvent] = []

    /// 当 ~/.Trash 目录发生增删或倾倒变化时回调，驱动磁盘与废纸篓容量仪表盘秒级刷新
    var onTrashDirectoryChanged: (() -> Void)?

    private var fileDescriptor: Int32 = -1
    private var dispatchSource: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var knownTrashAppPaths = Set<String>()
    private let watchQueue = DispatchQueue(label: "com.trickpipiliu.MacAppCleaner.trashwatcher", qos: .utility)

    var trashDirectoryURL: URL {
        URL(fileURLWithPath: "\(NSHomeDirectory())/.Trash")
    }

    func startMonitoring() {
        guard !isMonitoring else { return }
        let trashPath = trashDirectoryURL.path
        try? FileManager.default.createDirectory(atPath: trashPath, withIntermediateDirectories: true)

        knownTrashAppPaths = currentAppBundlePathsInTrash()

        let fd = open(trashPath, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: watchQueue
        )

        source.setEventHandler { [weak self] in
            self?.scheduleDebouncedTrashCheck()
        }

        source.setCancelHandler {
            close(fd)
        }

        source.resume()
        dispatchSource = source
        isMonitoring = true
        requestNotificationAuthorizationIfBundled()
    }

    func stopMonitoring() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        dispatchSource?.cancel()
        dispatchSource = nil
        fileDescriptor = -1
        isMonitoring = false
    }

    /// 判断废纸篓里的应用是否属于软件升级覆盖（/Applications 仍存在同 BundleID 的新版本，严禁误删在用软件配置）
    nonisolated static func isUpgradeReplacement(trashedBundleID: String, installedApps: [InstalledApp]) -> Bool {
        let lower = trashedBundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return installedApps.contains { $0.bundleIdentifier.lowercased() == lower }
    }

    /// 手动扫描当前废纸篓里所有现存的 .app 并检查是否仍有未清残留（内置升级覆盖保护，跳过仍在 /Applications 安装的同名应用）
    func scanExistingAppsInTrashNow() async -> [TrashAppDetectionEvent] {
        let paths = Array(currentAppBundlePathsInTrash()).sorted()
        let events = await Task.detached(priority: .userInitiated) { () -> [TrashAppDetectionEvent] in
            let installed = AppScanner.scanInstalledApps()
            var found: [TrashAppDetectionEvent] = []
            for path in paths {
                let url = URL(fileURLWithPath: path)
                guard let app = AppScanner.inspectSingleAppBundle(at: url, isInTrash: true),
                      !app.isAppleProtected else {
                    continue
                }
                if Self.isUpgradeReplacement(trashedBundleID: app.bundleIdentifier, installedApps: installed) {
                    continue
                }
                let leftovers = LeftoverScanner.scanLeftovers(
                    for: app,
                    includeAppBundleItself: false,
                    otherInstalledApps: installed
                )
                if !leftovers.isEmpty {
                    found.append(
                        TrashAppDetectionEvent(
                            detectedAt: Date(),
                            trashedApp: app,
                            leftovers: leftovers
                        )
                    )
                }
            }
            return found
        }.value

        if let first = events.first {
            activeAlertEvent = first
            AppDelegate.shared?.showMainConsoleWindow()
        }
        for ev in events {
            if !recentDetections.contains(where: { $0.trashedApp.id == ev.trashedApp.id }) {
                recentDetections.insert(ev, at: 0)
            }
        }
        return events
    }

    nonisolated private func scheduleDebouncedTrashCheck() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.debounceWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    self?.onTrashDirectoryChanged?()
                    await self?.checkForNewlyTrashedApps()
                }
            }
            self.debounceWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
        }
    }

    private func checkForNewlyTrashedApps() async {
        let currentSet = currentAppBundlePathsInTrash()
        let newlyAdded = currentSet.subtracting(knownTrashAppPaths)
        knownTrashAppPaths = currentSet

        guard !newlyAdded.isEmpty else { return }

        for newAppPath in newlyAdded {
            let appURL = URL(fileURLWithPath: newAppPath)
            let eventOpt = await Task.detached(priority: .userInitiated) { () -> TrashAppDetectionEvent? in
                guard let app = AppScanner.inspectSingleAppBundle(at: appURL, isInTrash: true),
                      !app.isAppleProtected else {
                    return nil
                }
                let installed = AppScanner.scanInstalledApps()
                // 升级替换保护：若同名同 BundleID 的新版本刚在 /Applications 覆盖安装，不提醒删配置
                if Self.isUpgradeReplacement(trashedBundleID: app.bundleIdentifier, installedApps: installed) {
                    return nil
                }
                let leftovers = LeftoverScanner.scanLeftovers(
                    for: app,
                    includeAppBundleItself: false,
                    otherInstalledApps: installed
                )
                guard !leftovers.isEmpty else { return nil }
                return TrashAppDetectionEvent(
                    detectedAt: Date(),
                    trashedApp: app,
                    leftovers: leftovers
                )
            }.value

            if let event = eventOpt {
                recentDetections.removeAll { $0.trashedApp.id == event.trashedApp.id }
                recentDetections.insert(event, at: 0)
                activeAlertEvent = event
                postSystemNotification(for: event)
                // 即使当前处于菜单栏静默模式 (.accessory)，捕获到卸载事件时自动唤醒主窗口弹出清理确认面板
                AppDelegate.shared?.showMainConsoleWindow()
            }
        }
    }

    private func currentAppBundlePathsInTrash() -> Set<String> {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: trashDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var paths = Set<String>()
        for url in children where url.pathExtension.lowercased() == "app" {
            paths.insert(url.standardizedFileURL.path)
        }
        return paths
    }

    private func requestNotificationAuthorizationIfBundled() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postSystemNotification(for event: TrashAppDetectionEvent) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = "发现「\(event.trashedApp.displayName)」遗留文件"
        content.body = "共检测到 \(event.leftovers.count) 项关联残留（\(ByteFormatter.string(from: event.totalLeftoverBytes))），点击查看并安全移入废纸篓。"
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: "trash-\(event.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }
}
