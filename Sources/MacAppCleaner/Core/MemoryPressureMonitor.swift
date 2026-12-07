import Foundation
import AppKit
import Darwin

/// 系统内存压力健康等级（对齐 macOS 活动监视器三色内存压力标准）
enum MemoryPressureLevel: String, Equatable {
    case normal = "内存充裕"
    case warning = "压力偏高"
    case critical = "内存告急"

    var badgeText: String { rawValue }
}

/// 单个用户前台应用的真实物理内存占用快照（已自动合并主进程与全部 Renderer/Plugin 子进程 phys_footprint）
struct MemoryAppConsumer: Identifiable, Equatable {
    let id: String                  // bundleURL.path 或 pid 字符串
    let pid: pid_t
    let name: String
    let bundleIdentifier: String
    let footprintBytes: Int64
    let processCount: Int           // 主进程 + 关联子进程总数
    let icon: NSImage

    static func == (lhs: MemoryAppConsumer, rhs: MemoryAppConsumer) -> Bool {
        lhs.id == rhs.id
            && lhs.pid == rhs.pid
            && lhs.footprintBytes == rhs.footprintBytes
            && lhs.processCount == rhs.processCount
    }
}

/// 全机物理内存、压缩内存、交换空间与 Top 3 内存大户综合快照
struct SystemMemorySnapshot: Equatable {
    let totalBytes: Int64
    let usedBytes: Int64
    let appMemoryBytes: Int64
    let wiredBytes: Int64
    let compressedBytes: Int64
    let cachedFilesBytes: Int64
    let swapUsedBytes: Int64
    let pressureLevel: MemoryPressureLevel
    let topConsumers: [MemoryAppConsumer]
    let updatedAt: Date

    var availableBytes: Int64 {
        max(0, totalBytes - usedBytes)
    }

    var usedRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    var usedPercentageInt: Int {
        Int((usedRatio * 100.0).rounded())
    }

    static let empty = SystemMemorySnapshot(
        totalBytes: Int64(ProcessInfo.processInfo.physicalMemory),
        usedBytes: 0,
        appMemoryBytes: 0,
        wiredBytes: 0,
        compressedBytes: 0,
        cachedFilesBytes: 0,
        swapUsedBytes: 0,
        pressureLevel: .normal,
        topConsumers: [],
        updatedAt: .distantPast
    )
}

/// 单条高内存优化清理建议（纯只读诊断，绝不自动触发任何清理）
struct MemoryOptimizationRecommendation: Identifiable, Equatable {
    let id: String
    let icon: String
    let title: String
    let detail: String
    let isHighPriority: Bool
}

/// 当系统内存压力偏高或告急时生成的结构化优化建议方案
struct MemoryOptimizationPlan: Equatable {
    let pressureLevel: MemoryPressureLevel
    let headline: String
    let safetyNotice: String
    let recommendations: [MemoryOptimizationRecommendation]
    let canOfferPurgeFileCache: Bool
    let reclaimableFileCacheBytes: Int64
    let suggestedAppCount: Int
    let suggestedAppTotalBytes: Int64
}

/// 菜单栏内存优化动作的显式用户二次确认状态（严禁跳过确认直接退出应用或清理缓存）
enum MemoryCleanupConfirmation: Equatable {
    /// 确认温和退出单个高占用应用
    case singleApp(MemoryAppConsumer)
    /// 批量勾选要温和退出的应用（默认全不勾选，必须由用户主动勾选并再次确认）
    case batchApps(selectedIDs: Set<String>)
    /// 确认调用 macOS 原生 purge 释放只读文件缓存（不关闭任何应用）
    case purgeFileCache(estimatedBytes: Int64)
}

/// 基于 Darwin Mach VM (`host_statistics64`) 与 `proc_pid_rusage` 的轻量级实时内存压力与 Top 3 大户监控引擎
@MainActor
final class MemoryPressureMonitor: ObservableObject {

    private static let showMemoryInMenuBarKey = "MacAppCleaner.MenuBarShowMemoryPercent"
    nonisolated static let purgeBinaryPath = "/usr/sbin/purge"
    nonisolated static let minFileCacheBytesForPurgeAdvice: Int64 = 1_073_741_824 // 1 GB

    /// 绝对禁止出现在「一键退出内存大户」列表中的核心桌面、终端、系统设置与本工具自身 Bundle ID（全小写）
    nonisolated static let protectedSessionBundleIDs: Set<String> = SafetyGuard.protectedRunningProcessBundleIDs.union([
        "com.apple.systempreferences",
        "com.apple.settings",
        "com.apple.activitymonitor"
    ])

    /// 常见浏览器 Bundle ID 关键字（用于给出关闭标签页/保存网页表单的针对性建议）
    nonisolated private static let browserBundleKeywords: [String] = [
        "chrome", "safari", "firefox", "edgemac", "arc", "brave", "opera", "vivaldi", "orion"
    ]

    /// 常见开发/创作/办公编辑软件关键字（用于强化未保存文档/代码提醒）
    nonisolated private static let editorAndCreativeKeywords: [String] = [
        "xcode", "cursor", "vscode", "jetbrains", "rider", "intellij", "pycharm", "webstorm",
        "figma", "adobe", "photoshop", "premiere", "finalcut", "blender", "word", "excel",
        "powerpoint", "pages", "numbers", "keynote", "wps", "obsidian", "notion"
    ]

    @Published private(set) var snapshot: SystemMemorySnapshot = .empty
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var quittingAppID: String? = nil
    @Published private(set) var isPurgingFileCache: Bool = false
    @Published private(set) var lastQuitFeedback: String? = nil
    @Published private(set) var lastFeedbackIsWarning: Bool = false
    @Published private(set) var pendingConfirmation: MemoryCleanupConfirmation? = nil

    @Published var showMemoryPercentInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showMemoryPercentInMenuBar, forKey: Self.showMemoryInMenuBarKey)
            reconfigurePollingTimer()
            if showMemoryPercentInMenuBar {
                refreshAsync(includeTopProcesses: false)
            }
        }
    }

    private var periodicTimer: Timer?
    private var activeObserversCount: Int = 0

    /// 当前快照对应的内存偏高优化建议（内存充裕时为 nil）
    var optimizationPlan: MemoryOptimizationPlan? {
        Self.buildOptimizationPlan(for: snapshot)
    }

    /// 是否有正在执行中的内存清理或退出任务
    var isBusy: Bool {
        quittingAppID != nil || isPurgingFileCache
    }

    init() {
        if UserDefaults.standard.object(forKey: Self.showMemoryInMenuBarKey) == nil {
            self.showMemoryPercentInMenuBar = false
        } else {
            self.showMemoryPercentInMenuBar = UserDefaults.standard.bool(forKey: Self.showMemoryInMenuBarKey)
        }

        // 启动时先毫秒级采样全机 VM 指标（不枚举全部进程，零启动延迟）；按需启动定时器实现低功耗驻留
        self.snapshot = Self.querySystemMemoryMetrics(topAppCandidates: [])
        reconfigurePollingTimer()
    }

    /// 视图可见时开启高频观察（菜单栏弹窗或守护页打开期间）
    func beginActiveObservation() {
        activeObserversCount += 1
        reconfigurePollingTimer()
    }

    /// 视图不可见时结束高频观察（若状态栏也未开启内存 %，自动完全停表省电）
    func endActiveObservation() {
        activeObserversCount = max(0, activeObserversCount - 1)
        reconfigurePollingTimer()
    }

    private func reconfigurePollingTimer() {
        periodicTimer?.invalidate()
        periodicTimer = nil

        let interval: TimeInterval
        let tolerance: TimeInterval
        if activeObserversCount > 0 {
            interval = 6.0
            tolerance = 1.0
        } else if showMemoryPercentInMenuBar {
            interval = 20.0
            tolerance = 5.0
        } else {
            return
        }

        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAsync(includeTopProcesses: false)
            }
        }
        timer.tolerance = tolerance
        periodicTimer = timer
    }

    /// 异步刷新内存压力与（按需）Top 3 内存大户列表
    func refreshAsync(includeTopProcesses: Bool = true) {
        guard !isRefreshing else { return }
        isRefreshing = true

        let appCandidates: [RunningRegularAppCandidate] = includeTopProcesses
            ? Self.collectEligibleRegularAppCandidates()
            : []
        let previousTop = snapshot.topConsumers

        Task.detached(priority: .utility) { [weak self] in
            let measured = Self.querySystemMemoryMetrics(
                topAppCandidates: appCandidates,
                fallbackTopConsumers: includeTopProcesses ? [] : previousTop
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = measured
                self.reconcilePendingConfirmationWithSnapshot(measured)
                self.isRefreshing = false
            }
        }
    }

    private func reconcilePendingConfirmationWithSnapshot(_ measured: SystemMemorySnapshot) {
        guard let pending = pendingConfirmation else { return }
        switch pending {
        case .singleApp(let target):
            let stillRunning = NSWorkspace.shared.runningApplications.contains {
                $0.processIdentifier == target.pid
                    || (!target.bundleIdentifier.isEmpty
                        && $0.bundleIdentifier?.lowercased() == target.bundleIdentifier.lowercased())
            }
            if !stillRunning {
                pendingConfirmation = nil
            }
        case .batchApps(let selectedIDs):
            let validIDs = Set(measured.topConsumers.map(\.id))
            let pruned = selectedIDs.intersection(validIDs)
            if measured.topConsumers.isEmpty {
                pendingConfirmation = nil
            } else if pruned != selectedIDs {
                pendingConfirmation = .batchApps(selectedIDs: pruned)
            }
        case .purgeFileCache:
            break
        }
    }

    // MARK: - 显式「先确认、后清理」状态机（零自动清理，杜绝误点丢数据）

    /// 请求温和退出单个高占用应用（仅进入二次确认态，不会立即退出应用）
    func requestSingleAppQuitConfirmation(_ consumer: MemoryAppConsumer) {
        guard !isBusy else { return }
        guard Self.isSafeToOfferGentleQuit(
            bundleIdentifier: consumer.bundleIdentifier,
            isRegularActivationPolicy: true,
            selfPID: ProcessInfo.processInfo.processIdentifier,
            targetPID: consumer.pid
        ) else {
            return
        }
        pendingConfirmation = .singleApp(consumer)
    }

    /// 打开批量勾选释放面板（默认全部不勾选，必须由用户主动勾选并再次点击确认）
    func requestBatchQuitSelection() {
        guard !isBusy, !snapshot.topConsumers.isEmpty else { return }
        pendingConfirmation = .batchApps(selectedIDs: [])
    }

    /// 在批量确认面板中切换单个应用的勾选状态
    func toggleBatchSelection(appID: String) {
        guard case .batchApps(var selectedIDs) = pendingConfirmation else { return }
        if selectedIDs.contains(appID) {
            selectedIDs.remove(appID)
        } else if snapshot.topConsumers.contains(where: { $0.id == appID }) {
            selectedIDs.insert(appID)
        }
        pendingConfirmation = .batchApps(selectedIDs: selectedIDs)
    }

    /// 请求释放系统文件缓存（仅进入二次确认态，不会立即执行 purge）
    func requestPurgeFileCacheConfirmation() {
        guard !isBusy else { return }
        pendingConfirmation = .purgeFileCache(estimatedBytes: snapshot.cachedFilesBytes)
    }

    /// 取消当前待确认操作（未做任何改动）
    func cancelPendingConfirmation() {
        pendingConfirmation = nil
    }

    /// 在确认退出前将目标应用唤至前台，方便用户先核对并保存未提交的文档或表单
    func bringAppToFrontForCheck(_ consumer: MemoryAppConsumer) {
        let match = NSWorkspace.shared.runningApplications.first { app in
            if app.processIdentifier == consumer.pid { return true }
            if !consumer.bundleIdentifier.isEmpty,
               app.bundleIdentifier?.lowercased() == consumer.bundleIdentifier.lowercased() {
                return true
            }
            return false
        }
        _ = match?.activate()
    }

    /// 仅当用户显式点击「确认」按钮后，才执行对应的温和退出或系统文件缓存释放
    func confirmAndExecutePendingCleanup() {
        guard !isBusy, let pending = pendingConfirmation else { return }

        switch pending {
        case .singleApp(let consumer):
            pendingConfirmation = nil
            executeConfirmedGentleQuit(consumers: [consumer])

        case .batchApps(let selectedIDs):
            let targets = snapshot.topConsumers.filter { selectedIDs.contains($0.id) }
            guard !targets.isEmpty else { return }
            pendingConfirmation = nil
            executeConfirmedGentleQuit(consumers: targets)

        case .purgeFileCache:
            pendingConfirmation = nil
            executeConfirmedPurgeFileCache()
        }
    }

    /// 温和退出已经过用户确认的内存大户应用（100% 仅发送标准 AppleEvent 退出信号，严禁 kill -9 / forceTerminate 以防丢失未保存文档！）
    private func executeConfirmedGentleQuit(consumers: [MemoryAppConsumer]) {
        guard !isBusy else { return }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let safeConsumers = consumers.filter { consumer in
            Self.isSafeToOfferGentleQuit(
                bundleIdentifier: consumer.bundleIdentifier,
                isRegularActivationPolicy: true,
                selfPID: selfPID,
                targetPID: consumer.pid
            )
        }
        guard !safeConsumers.isEmpty else {
            refreshAsync(includeTopProcesses: true)
            return
        }

        let runningApps = NSWorkspace.shared.runningApplications
        var matchedPairs: [(consumer: MemoryAppConsumer, app: NSRunningApplication)] = []
        for consumer in safeConsumers {
            if let targetApp = runningApps.first(where: { app in
                if app.processIdentifier == consumer.pid { return true }
                if !consumer.bundleIdentifier.isEmpty,
                   app.bundleIdentifier?.lowercased() == consumer.bundleIdentifier.lowercased() {
                    return true
                }
                return false
            }) {
                matchedPairs.append((consumer, targetApp))
            }
        }

        guard !matchedPairs.isEmpty else {
            refreshAsync(includeTopProcesses: true)
            return
        }

        quittingAppID = matchedPairs.first?.consumer.id
        lastQuitFeedback = nil
        lastFeedbackIsWarning = false

        for pair in matchedPairs {
            _ = pair.app.terminate()
        }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self else { return }

            let stillOpen = matchedPairs.filter { !$0.app.isTerminated }
            if let firstOpen = stillOpen.first {
                // 若应用有未保存文档弹出「是否保存」对话框，自动将其置于前台供用户安全确认保存，绝不强杀！
                _ = firstOpen.app.activate()
                try? await Task.sleep(nanoseconds: 650_000_000)
            }

            let terminatedPairs = matchedPairs.filter { $0.app.isTerminated }
            let remainingPairs = matchedPairs.filter { !$0.app.isTerminated }
            let freedBytes = terminatedPairs.reduce(Int64(0)) { $0 + $1.consumer.footprintBytes }

            self.quittingAppID = nil
            if matchedPairs.count == 1, let only = matchedPairs.first {
                if only.app.isTerminated {
                    self.lastFeedbackIsWarning = false
                    self.lastQuitFeedback = "已温和退出「\(only.consumer.name)」，预计释放约 \(ByteFormatter.string(from: only.consumer.footprintBytes))"
                } else {
                    self.lastFeedbackIsWarning = true
                    self.lastQuitFeedback = "已向「\(only.consumer.name)」发送温和退出请求，若有未保存文档请在应用窗口确认保存"
                }
            } else {
                if remainingPairs.isEmpty {
                    self.lastFeedbackIsWarning = false
                    self.lastQuitFeedback = "已温和退出 \(terminatedPairs.count) 个应用，预计释放约 \(ByteFormatter.string(from: freedBytes))"
                } else {
                    let waitNames = remainingPairs.map(\.consumer.name).joined(separator: "、")
                    self.lastFeedbackIsWarning = true
                    if terminatedPairs.isEmpty {
                        self.lastQuitFeedback = "已向「\(waitNames)」发送退出请求，请在前台窗口确认是否保存未提交文档"
                    } else {
                        self.lastQuitFeedback = "已退出 \(terminatedPairs.count) 个应用（约 \(ByteFormatter.string(from: freedBytes))）；「\(waitNames)」正等待保存确认"
                    }
                }
            }
            self.refreshAsync(includeTopProcesses: true)
        }
    }

    /// 经用户确认后调用 macOS 原生 `/usr/sbin/purge` 释放只读文件缓存（零应用退出、零未保存数据风险）
    private func executeConfirmedPurgeFileCache() {
        guard !isBusy else { return }
        guard FileManager.default.isExecutableFile(atPath: Self.purgeBinaryPath) else {
            lastFeedbackIsWarning = true
            lastQuitFeedback = "当前系统未找到 /usr/sbin/purge 原生工具，无法释放文件缓存"
            return
        }

        let beforeCachedBytes = snapshot.cachedFilesBytes
        isPurgingFileCache = true
        lastQuitFeedback = nil
        lastFeedbackIsWarning = false

        Task.detached(priority: .userInitiated) { [weak self] in
            let adminRes = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: Self.purgeBinaryPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isPurgingFileCache = false
                if adminRes.succeeded {
                    self.lastFeedbackIsWarning = false
                    self.lastQuitFeedback = "已安全释放系统文件缓存（操作前可回收约 \(ByteFormatter.string(from: beforeCachedBytes))），未关闭任何应用"
                } else {
                    self.lastFeedbackIsWarning = true
                    self.lastQuitFeedback = "已取消释放系统文件缓存：\(adminRes.errorMessage ?? "未通过管理员授权")"
                }
                self.refreshAsync(includeTopProcesses: true)
            }
        }
    }

    // MARK: - 纯函数安全准入、压力分级与智能优化建议（供 SelfTestRunner 回归单测）

    /// 当内存压力偏高或告急时，基于实时物理内存指标生成可落地、零自动清理风险的优化建议方案
    nonisolated static func buildOptimizationPlan(
        for snapshot: SystemMemorySnapshot,
        purgeBinaryAvailable: Bool = FileManager.default.isExecutableFile(atPath: MemoryPressureMonitor.purgeBinaryPath)
    ) -> MemoryOptimizationPlan? {
        guard snapshot.pressureLevel != .normal else { return nil }

        let canPurge = purgeBinaryAvailable && snapshot.cachedFilesBytes >= minFileCacheBytesForPurgeAdvice
        let topTotalBytes = snapshot.topConsumers.reduce(Int64(0)) { $0 + $1.footprintBytes }
        let compressedRatio = snapshot.totalBytes > 0
            ? Double(snapshot.compressedBytes) / Double(snapshot.totalBytes)
            : 0.0

        var recs: [MemoryOptimizationRecommendation] = []

        // 建议 1：针对 Top 内存大户给出具体、防丢数据的操作指引
        if let top1 = snapshot.topConsumers.first {
            let lowerID = top1.bundleIdentifier.lowercased()
            let lowerName = top1.name.lowercased()
            let isBrowser = browserBundleKeywords.contains { lowerID.contains($0) || lowerName.contains($0) }
            let isEditor = editorAndCreativeKeywords.contains { lowerID.contains($0) || lowerName.contains($0) }

            let procSuffix = top1.processCount > 1 ? "（含 \(top1.processCount) 个进程）" : ""
            if isBrowser {
                recs.append(
                    MemoryOptimizationRecommendation(
                        id: "top-app-browser",
                        icon: "globe",
                        title: "优先处理高占用浏览器「\(top1.name)」",
                        detail: "当前占 \(ByteFormatter.string(from: top1.footprintBytes))\(procSuffix)；建议先关闭闲置标签页，或保存网页表单后再确认温和退出。",
                        isHighPriority: true
                    )
                )
            } else if isEditor {
                recs.append(
                    MemoryOptimizationRecommendation(
                        id: "top-app-editor",
                        icon: "doc.text.fill",
                        title: "先保存「\(top1.name)」再按需释放",
                        detail: "当前占 \(ByteFormatter.string(from: top1.footprintBytes))\(procSuffix)；请先确认代码/文档已保存，再关闭闲置窗口或确认温和退出。",
                        isHighPriority: true
                    )
                )
            } else {
                recs.append(
                    MemoryOptimizationRecommendation(
                        id: "top-app-general",
                        icon: "app.badge.checkmark",
                        title: "建议优先释放「\(top1.name)」",
                        detail: "当前占 \(ByteFormatter.string(from: top1.footprintBytes))\(procSuffix)；如暂不使用，请先保存数据后点击确认温和退出。",
                        isHighPriority: true
                    )
                )
            }
        } else {
            recs.append(
                MemoryOptimizationRecommendation(
                    id: "system-only-pressure",
                    icon: "cpu",
                    title: "高占用主要来自系统组件或后台服务",
                    detail: "为防止误伤桌面与终端会话，未列出可直退应用；建议保存文档后在「活动监视器」排查，或尝试释放系统文件缓存。",
                    isHighPriority: true
                )
            )
        }

        // 建议 2：交换空间 / 压缩内存偏高预警
        if snapshot.swapUsedBytes >= 2_147_483_648 || compressedRatio >= 0.22 {
            recs.append(
                MemoryOptimizationRecommendation(
                    id: "swap-compression",
                    icon: "arrow.triangle.2.circlepath.circle",
                    title: "交换空间与压缩内存偏高",
                    detail: "已使用交换 \(ByteFormatter.compactDiskString(from: snapshot.swapUsedBytes))、压缩 \(ByteFormatter.compactDiskString(from: snapshot.compressedBytes))，持续高频读写硬盘会拖慢流畅度，建议释放 1～2 个闲置大应用。",
                    isHighPriority: snapshot.pressureLevel == .critical
                )
            )
        }

        // 建议 3：可安全释放的系统只读文件缓存
        if canPurge {
            recs.append(
                MemoryOptimizationRecommendation(
                    id: "purge-file-cache",
                    icon: "sparkles",
                    title: "可安全释放文件缓存（约 \(ByteFormatter.string(from: snapshot.cachedFilesBytes))）",
                    detail: "经你确认并验证管理员密码后调用原生 purge 释放只读文件缓冲，不关闭任何软件、零数据丢失风险。",
                    isHighPriority: false
                )
            )
        }

        let headline: String = {
            if snapshot.pressureLevel == .critical {
                return "内存告急（已用 \(snapshot.usedPercentageInt)%）· 建议先保存数据再释放"
            } else {
                return "内存压力偏高（已用 \(snapshot.usedPercentageInt)%）· 优化清理建议"
            }
        }()

        return MemoryOptimizationPlan(
            pressureLevel: snapshot.pressureLevel,
            headline: headline,
            safetyNotice: "以下清理均需你主动确认才会执行，绝不自动退出或强杀进程，避免数据丢失。",
            recommendations: recs,
            canOfferPurgeFileCache: canPurge,
            reclaimableFileCacheBytes: snapshot.cachedFilesBytes,
            suggestedAppCount: snapshot.topConsumers.count,
            suggestedAppTotalBytes: topTotalBytes
        )
    }

    /// 判定某应用是否允许展示在菜单栏「一键温和退出」列表中
    nonisolated static func isSafeToOfferGentleQuit(
        bundleIdentifier: String,
        isRegularActivationPolicy: Bool,
        selfPID: pid_t,
        targetPID: pid_t
    ) -> Bool {
        guard isRegularActivationPolicy else { return false }
        guard targetPID > 1, targetPID != selfPID else { return false }
        let lower = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return false }
        if protectedSessionBundleIDs.contains(lower) {
            return false
        }
        if let myBundleID = Bundle.main.bundleIdentifier?.lowercased(), lower == myBundleID {
            return false
        }
        return true
    }

    /// 综合内核 memorystatus 压力码与物理占用比计算健康等级
    nonisolated static func evaluatePressureLevel(
        kernelPressureRaw: Int32,
        usedRatio: Double,
        compressedRatio: Double,
        swapUsedBytes: Int64
    ) -> MemoryPressureLevel {
        if kernelPressureRaw >= 4 || usedRatio >= 0.94 {
            return .critical
        }
        if kernelPressureRaw == 2 || usedRatio >= 0.85 || compressedRatio >= 0.26 || swapUsedBytes >= 4_294_967_296 {
            return .warning
        }
        return .normal
    }

    // MARK: - 底层 Darwin Mach VM 与多进程足迹聚合采样

    struct RunningRegularAppCandidate: Sendable {
        let id: String
        let rootPID: pid_t
        let name: String
        let bundleIdentifier: String
        let bundlePathPrefix: String
        let icon: NSImage
    }

    private static func collectEligibleRegularAppCandidates() -> [RunningRegularAppCandidate] {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var list: [RunningRegularAppCandidate] = []

        for app in NSWorkspace.shared.runningApplications {
            let isRegular = (app.activationPolicy == .regular)
            let bid = app.bundleIdentifier ?? ""
            guard isSafeToOfferGentleQuit(
                bundleIdentifier: bid,
                isRegularActivationPolicy: isRegular,
                selfPID: selfPID,
                targetPID: app.processIdentifier
            ) else {
                continue
            }
            guard let bundleURL = app.bundleURL else { continue }
            let stdBundlePath = bundleURL.standardizedFileURL.path
            let name = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
            let icon = app.icon ?? FileIconCache.shared.icon(forPath: stdBundlePath, isPackage: true)
            icon.size = NSSize(width: 32, height: 32)

            list.append(
                RunningRegularAppCandidate(
                    id: stdBundlePath,
                    rootPID: app.processIdentifier,
                    name: name,
                    bundleIdentifier: bid,
                    bundlePathPrefix: stdBundlePath.hasSuffix("/") ? stdBundlePath : (stdBundlePath + "/"),
                    icon: icon
                )
            )
        }
        return list
    }

    nonisolated static func querySystemMemoryMetrics(
        topAppCandidates: [RunningRegularAppCandidate],
        fallbackTopConsumers: [MemoryAppConsumer] = []
    ) -> SystemMemorySnapshot {
        let totalRAM = Int64(ProcessInfo.processInfo.physicalMemory)

        // 1. 采集 Mach host_statistics64（注意释放 mach_host_self 端口发送权防止句柄泄漏！）
        let hostPort = mach_host_self()
        defer {
            mach_port_deallocate(mach_task_self_, hostPort)
        }

        var pageSizeVal: vm_size_t = 0
        host_page_size(hostPort, &pageSizeVal)
        let pageBytes = Int64(pageSizeVal > 0 ? pageSizeVal : vm_kernel_page_size)

        var vmStat = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStat) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        var appMem: Int64 = 0
        var wiredMem: Int64 = 0
        var compressedMem: Int64 = 0
        var cachedFilesMem: Int64 = 0
        var usedMem: Int64 = 0

        if kr == KERN_SUCCESS {
            let internalPages = Int64(vmStat.internal_page_count)
            let purgeablePages = Int64(vmStat.purgeable_count)
            appMem = max(0, internalPages - purgeablePages) * pageBytes
            wiredMem = Int64(vmStat.wire_count) * pageBytes
            compressedMem = Int64(vmStat.compressor_page_count) * pageBytes
            cachedFilesMem = Int64(vmStat.external_page_count + vmStat.purgeable_count) * pageBytes
            usedMem = min(totalRAM, appMem + wiredMem + compressedMem)
        }

        // 2. 读取内核内存压力等级与 Swap 使用量
        var kernelPressure: Int32 = 1
        var pressureSize = MemoryLayout<Int32>.size
        _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &kernelPressure, &pressureSize, nil, 0)

        var swapInfo = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapUsed: Int64 = (sysctlbyname("vm.swapusage", &swapInfo, &swapSize, nil, 0) == 0)
            ? Int64(swapInfo.xsu_used)
            : 0

        let usedRatio = totalRAM > 0 ? Double(usedMem) / Double(totalRAM) : 0
        let compRatio = totalRAM > 0 ? Double(compressedMem) / Double(totalRAM) : 0
        let level = evaluatePressureLevel(
            kernelPressureRaw: kernelPressure,
            usedRatio: usedRatio,
            compressedRatio: compRatio,
            swapUsedBytes: swapUsed
        )

        // 3. 按需聚合前台用户应用（含 Chrome/Cursor/Safari 全部子进程）真实 phys_footprint 选出 Top 3
        let topThree: [MemoryAppConsumer]
        if !topAppCandidates.isEmpty {
            topThree = computeTopConsumers(for: topAppCandidates, maxCount: 3)
        } else {
            topThree = fallbackTopConsumers
        }

        return SystemMemorySnapshot(
            totalBytes: totalRAM,
            usedBytes: usedMem,
            appMemoryBytes: appMem,
            wiredBytes: wiredMem,
            compressedBytes: compressedMem,
            cachedFilesBytes: cachedFilesMem,
            swapUsedBytes: swapUsed,
            pressureLevel: level,
            topConsumers: topThree,
            updatedAt: Date()
        )
    }

    nonisolated private static func computeTopConsumers(
        for candidates: [RunningRegularAppCandidate],
        maxCount: Int
    ) -> [MemoryAppConsumer] {
        guard !candidates.isEmpty else { return [] }

        let estimatedCount = max(512, Int(proc_listallpids(nil, 0)) + 64)
        var pids = [pid_t](repeating: 0, count: estimatedCount)
        let bytesWritten = pids.withUnsafeMutableBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return 0 }
            return proc_listallpids(base, Int32(rawBuf.count))
        }
        guard bytesWritten > 0 else { return [] }
        // 注意：proc_listallpids 返回值为填入数组的 PID 个数（部分版本返回字节或个数，取安全上界并过滤 pid > 0）
        let slotLimit = min(pids.count, Int(bytesWritten))

        var footprintByAppIndex = [Int64](repeating: 0, count: candidates.count)
        var procCountByAppIndex = [Int](repeating: 0, count: candidates.count)

        var pidToCandidateIndex: [pid_t: Int] = [:]
        for (idx, cand) in candidates.enumerated() {
            pidToCandidateIndex[cand.rootPID] = idx
        }

        let pathBufferLen = UInt32(4 * MAXPATHLEN)
        var pathBuf = [CChar](repeating: 0, count: Int(pathBufferLen))

        for i in 0..<slotLimit {
            let pid = pids[i]
            guard pid > 0 else { continue }

            var matchedIdx: Int? = pidToCandidateIndex[pid]
            if matchedIdx == nil {
                let pathLen = proc_pidpath(pid, &pathBuf, pathBufferLen)
                if pathLen > 0 {
                    let execPath = String(cString: pathBuf)
                    // 快速剪枝 macOS 系统守护进程，减少不必要的线性前缀扫描
                    if execPath.hasPrefix("/System/")
                        || execPath.hasPrefix("/usr/")
                        || execPath.hasPrefix("/sbin/")
                        || execPath.hasPrefix("/bin/")
                        || execPath.hasPrefix("/Library/Apple/") {
                        continue
                    }
                    for (cIdx, cand) in candidates.enumerated() where execPath.hasPrefix(cand.bundlePathPrefix) {
                        matchedIdx = cIdx
                        break
                    }
                }
            }

            guard let appIdx = matchedIdx else { continue }
            let footprint = queryProcessPhysicalFootprint(pid: pid)
            if footprint > 0 {
                footprintByAppIndex[appIdx] += footprint
                procCountByAppIndex[appIdx] += 1
            }
        }

        var consumers: [MemoryAppConsumer] = []
        consumers.reserveCapacity(candidates.count)
        for (idx, cand) in candidates.enumerated() where footprintByAppIndex[idx] > 0 {
            consumers.append(
                MemoryAppConsumer(
                    id: cand.id,
                    pid: cand.rootPID,
                    name: cand.name,
                    bundleIdentifier: cand.bundleIdentifier,
                    footprintBytes: footprintByAppIndex[idx],
                    processCount: max(1, procCountByAppIndex[idx]),
                    icon: cand.icon
                )
            )
        }

        consumers.sort { $0.footprintBytes > $1.footprintBytes }
        return Array(consumers.prefix(maxCount))
    }

    nonisolated static func queryProcessPhysicalFootprint(pid: pid_t) -> Int64 {
        var rusage = rusage_info_v4()
        let kr = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
            let rawPtr = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self)
            return proc_pid_rusage(pid, RUSAGE_INFO_V4, rawPtr)
        }
        if kr == 0 && rusage.ri_phys_footprint > 0 {
            return Int64(rusage.ri_phys_footprint)
        }

        var taskInfo = proc_taskinfo()
        let expectedSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let gotSize = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, expectedSize)
        if gotSize == expectedSize && taskInfo.pti_resident_size > 0 {
            return Int64(taskInfo.pti_resident_size)
        }
        return 0
    }
}
