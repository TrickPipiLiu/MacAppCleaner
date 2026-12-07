import Foundation
import AppKit
import UserNotifications

/// 低磁盘空间预警阈值档位（按 macOS 访达一致的十进制 GB 计算：1 GB = 1,000,000,000 字节）
enum LowSpaceThreshold: Int, CaseIterable, Identifiable {
    case disabled = 0
    case gb10 = 10
    case gb20 = 20
    case gb30 = 30
    case gb50 = 50

    var id: Int { rawValue }

    var thresholdBytes: Int64 {
        Int64(rawValue) * 1_000_000_000
    }

    var label: String {
        switch self {
        case .disabled: return "关闭预警"
        case .gb10:     return "低于 10 GB"
        case .gb20:     return "低于 20 GB（推荐）"
        case .gb30:     return "低于 30 GB"
        case .gb50:     return "低于 50 GB"
        }
    }

    var shortLabel: String {
        switch self {
        case .disabled: return "已关闭"
        case .gb10:     return "< 10 GB"
        case .gb20:     return "< 20 GB"
        case .gb30:     return "< 30 GB"
        case .gb50:     return "< 50 GB"
        }
    }
}

/// 磁盘空间健康度状态等级
enum DiskHealthLevel: Equatable {
    case healthy
    case caution
    case critical

    var badgeText: String {
        switch self {
        case .healthy:  return "空间充裕"
        case .caution:  return "空间偏紧"
        case .critical: return "空间告急"
        }
    }
}

/// 实时启动盘（APFS 数据宗卷）与个人废纸篓容量快照
struct DiskCapacitySnapshot: Equatable {
    let volumeName: String
    let totalBytes: Int64
    /// 与 macOS「访达 / 系统设置 → 储存空间」口径一致的真实可用容量（含系统可自动释放快照/缓存）
    let availableImportantBytes: Int64
    /// 底层物理未分配空闲块字节数
    let strictFreeBytes: Int64
    /// macOS 可在需要时自动回收释放的弹性空间（Purgeable）
    let purgeableBytes: Int64
    /// 实际已占用容量（Total - AvailableImportant）
    let usedBytes: Int64
    /// 个人废纸篓 (~/.Trash) 当前总占用体积
    let trashBytes: Int64
    /// 个人废纸篓顶层项目数量
    let trashItemCount: Int
    let sampledAt: Date

    var usedRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    var usedPercentInt: Int {
        Int((usedRatio * 100.0).rounded())
    }

    /// 供右上角菜单栏紧凑显示的剩余空间文案（如 "148 GB" 或 "9.4 GB"）
    var compactAvailableText: String {
        ByteFormatter.compactDiskString(from: availableImportantBytes)
    }

    func healthLevel(for threshold: LowSpaceThreshold) -> DiskHealthLevel {
        if availableImportantBytes > 0 {
            if availableImportantBytes < 10_000_000_000 || usedRatio >= 0.94 {
                return .critical
            }
            if threshold != .disabled && availableImportantBytes < threshold.thresholdBytes {
                return availableImportantBytes < (threshold.thresholdBytes / 2) ? .critical : .caution
            }
            if usedRatio >= 0.85 {
                return .caution
            }
        }
        return .healthy
    }
}

/// 菜单栏实时磁盘容量监控与智能低空间预警服务（零轮询卡顿、支持 6 小时冷却防骚扰）
@MainActor
final class DiskSpaceMonitor: ObservableObject {

    private static let thresholdDefaultsKey = "MacAppCleaner.LowDiskSpaceThresholdGB"
    private static let showTextInMenuBarKey = "MacAppCleaner.ShowAvailableDiskInMenuBar"
    private static let lastAlertTimestampKey = "MacAppCleaner.LastLowDiskAlertTimestamp"
    private static let lastAlertThresholdKey = "MacAppCleaner.LastLowDiskAlertThresholdGB"

    /// 同一阈值档位下最多每 6 小时推送一次系统通知，避免反复打扰用户
    nonisolated static let defaultAlertCooldownSeconds: TimeInterval = 6 * 3600

    @Published private(set) var snapshot: DiskCapacitySnapshot
    @Published private(set) var isRefreshing: Bool = false

    @Published var lowSpaceThreshold: LowSpaceThreshold {
        didSet {
            guard oldValue != lowSpaceThreshold else { return }
            UserDefaults.standard.set(lowSpaceThreshold.rawValue, forKey: Self.thresholdDefaultsKey)
            evaluateLowSpaceAlertIfNeeded(for: snapshot)
        }
    }

    @Published var showAvailableInMenuBar: Bool {
        didSet {
            guard oldValue != showAvailableInMenuBar else { return }
            UserDefaults.standard.set(showAvailableInMenuBar, forKey: Self.showTextInMenuBarKey)
        }
    }

    private var periodicTimer: Timer?
    private var isTaskInFlight: Bool = false
    private var cachedTrashBytes: Int64 = 0
    private var cachedTrashItemCount: Int = 0

    var isBelowAlertThreshold: Bool {
        guard lowSpaceThreshold != .disabled, snapshot.totalBytes > 0 else { return false }
        return snapshot.availableImportantBytes < lowSpaceThreshold.thresholdBytes
    }

    var currentHealthLevel: DiskHealthLevel {
        snapshot.healthLevel(for: lowSpaceThreshold)
    }

    init() {
        let savedRaw: Int = {
            if UserDefaults.standard.object(forKey: Self.thresholdDefaultsKey) != nil {
                return UserDefaults.standard.integer(forKey: Self.thresholdDefaultsKey)
            }
            return LowSpaceThreshold.gb20.rawValue
        }()
        self.lowSpaceThreshold = LowSpaceThreshold(rawValue: savedRaw) ?? .gb20

        if UserDefaults.standard.object(forKey: Self.showTextInMenuBarKey) != nil {
            self.showAvailableInMenuBar = UserDefaults.standard.bool(forKey: Self.showTextInMenuBarKey)
        } else {
            self.showAvailableInMenuBar = true
        }

        // 首屏亚毫秒级同步读取 APFS 宗卷元数据，确保菜单栏启动瞬间就有真实容量，随后异步补齐废纸篓体积
        self.snapshot = Self.queryVolumeMetrics(includeTrashSizing: false)
        startPeriodicMonitoring()
        refreshAsync()
    }

    func startPeriodicMonitoring() {
        guard periodicTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                // 后台定时轮询仅做亚毫秒级 APFS 卷元数据查询，复用缓存的废纸篓体积（废纸篓变动已由 TrashWatcher O_EVTONLY 事件精准驱动）
                self?.refreshAsync(includeTrashSizing: false)
            }
        }
        // 允许系统合并定时器唤醒，将后台能耗降至接近零
        timer.tolerance = 10.0
        periodicTimer = timer
    }

    func stopPeriodicMonitoring() {
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    /// 异步刷新宗卷容量与（按需）~/.Trash 废纸篓占用体积（全程后台队列 + 磁盘 I/O 礼让执行，绝不阻塞主线程或拖慢其他应用）
    func refreshAsync(includeTrashSizing: Bool = true) {
        guard !isTaskInFlight else { return }
        isTaskInFlight = true
        isRefreshing = true
        let prevTrashBytes = cachedTrashBytes
        let prevTrashCount = cachedTrashItemCount

        Task {
            let latest = await Task.detached(priority: .utility) {
                SystemResourceThrottle.withDiskIOThrottle {
                    Self.queryVolumeMetrics(
                        includeTrashSizing: includeTrashSizing,
                        fallbackTrashBytes: prevTrashBytes,
                        fallbackTrashItemCount: prevTrashCount
                    )
                }
            }.value

            if includeTrashSizing {
                self.cachedTrashBytes = latest.trashBytes
                self.cachedTrashItemCount = latest.trashItemCount
            }
            self.snapshot = latest
            self.isRefreshing = false
            self.isTaskInFlight = false
            self.evaluateLowSpaceAlertIfNeeded(for: latest)
        }
    }

    // MARK: - 智能低空间通知判定与推送

    private func evaluateLowSpaceAlertIfNeeded(for snap: DiskCapacitySnapshot) {
        let lastTs = UserDefaults.standard.double(forKey: Self.lastAlertTimestampKey)
        let lastDate: Date? = lastTs > 0 ? Date(timeIntervalSince1970: lastTs) : nil
        let lastThresholdGB = UserDefaults.standard.integer(forKey: Self.lastAlertThresholdKey)
        let now = Date()

        guard Self.shouldTriggerLowSpaceAlert(
            availableBytes: snap.availableImportantBytes,
            threshold: lowSpaceThreshold,
            lastAlertDate: lastDate,
            lastAlertedThresholdGB: lastThresholdGB,
            now: now,
            cooldownSeconds: Self.defaultAlertCooldownSeconds
        ) else {
            return
        }

        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastAlertTimestampKey)
        UserDefaults.standard.set(lowSpaceThreshold.rawValue, forKey: Self.lastAlertThresholdKey)
        postLowDiskNotification(for: snap, threshold: lowSpaceThreshold)
    }

    private func postLowDiskNotification(for snap: DiskCapacitySnapshot, threshold: LowSpaceThreshold) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }

        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }

        let content = UNMutableNotificationContent()
        content.title = "Mac 磁盘剩余空间低于 \(threshold.rawValue) GB"
        let availStr = ByteFormatter.string(from: snap.availableImportantBytes)
        if snap.trashBytes >= 100_000_000 {
            let trashStr = ByteFormatter.string(from: snap.trashBytes)
            content.body = "当前「\(snap.volumeName)」仅剩 \(availStr) 可用（废纸篓占 \(trashStr)），可点开右上角菜单栏快速清理纯缓存或检查废纸篓。"
        } else {
            content.body = "当前「\(snap.volumeName)」仅剩 \(availStr) 可用，建议通过 MacAppCleaner 扫描日常应用缓存或闲置大文件释放空间。"
        }
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: "macappcleaner.lowdisk.\(threshold.rawValue)",
            content: content,
            trigger: nil
        )
        center.add(req)
    }

    // MARK: - 纯函数核心采集与阈值判定（供 SelfTestRunner 自动化回归测试直接调用）

    nonisolated static func shouldTriggerLowSpaceAlert(
        availableBytes: Int64,
        threshold: LowSpaceThreshold,
        lastAlertDate: Date?,
        lastAlertedThresholdGB: Int,
        now: Date = Date(),
        cooldownSeconds: TimeInterval = defaultAlertCooldownSeconds
    ) -> Bool {
        guard threshold != .disabled, availableBytes > 0 else {
            return false
        }
        guard availableBytes < threshold.thresholdBytes else {
            return false
        }

        // 若用户刚手动调高/切换到了新的阈值档位且当前空间不足，立即响应一次提醒；同档位则遵守 6 小时防打扰冷却期
        if lastAlertedThresholdGB == threshold.rawValue,
           let last = lastAlertDate,
           now.timeIntervalSince(last) < cooldownSeconds {
            return false
        }
        return true
    }

    nonisolated static func queryVolumeMetrics(
        at path: String = NSHomeDirectory(),
        includeTrashSizing: Bool = false,
        fallbackTrashBytes: Int64 = 0,
        fallbackTrashItemCount: Int = 0
    ) -> DiskCapacitySnapshot {
        let targetURL = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]

        let values = try? targetURL.resourceValues(forKeys: keys)
        let volName = (values?.volumeName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "Macintosh HD"

        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let strictFree = Int64(values?.volumeAvailableCapacity ?? 0)
        let importantAvailRaw = values?.volumeAvailableCapacityForImportantUsage ?? Int64(strictFree)
        let importantAvail = max(strictFree, importantAvailRaw)
        let purgeable = max(0, importantAvail - strictFree)
        let used = max(0, total - importantAvail)

        var trashTotalBytes: Int64 = fallbackTrashBytes
        var trashCount: Int = fallbackTrashItemCount

        if includeTrashSizing {
            let trashURL = URL(fileURLWithPath: "\(NSHomeDirectory())/.Trash")
            if let children = try? FileManager.default.contentsOfDirectory(
                at: trashURL,
                includingPropertiesForKeys: nil,
                options: []
            ) {
                let meaningful = children.filter { $0.lastPathComponent != ".DS_Store" }
                trashCount = meaningful.count
                for itemURL in meaningful {
                    trashTotalBytes += SafetyGuard.calculateSizeBytes(at: itemURL)
                }
            }
        }

        return DiskCapacitySnapshot(
            volumeName: volName,
            totalBytes: total,
            availableImportantBytes: importantAvail,
            strictFreeBytes: strictFree,
            purgeableBytes: purgeable,
            usedBytes: used,
            trashBytes: trashTotalBytes,
            trashItemCount: trashCount,
            sampledAt: Date()
        )
    }
}
