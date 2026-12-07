import Foundation
import AppKit
import Darwin

/// 系统 CPU 实时负载健康等级
enum CPULoadLevel: String, Equatable {
    case normal = "负载平稳"
    case elevated = "负载偏高"
    case high = "持续高载"

    var badgeText: String { rawValue }
}

/// 单个用户前台应用的实时 CPU 占用快照（合并主进程与关联子进程，百分比口径对齐 macOS 活动监视器单核 100% 标准）
struct CPUAppConsumer: Identifiable, Equatable {
    let id: String                  // bundleURL.path
    let pid: pid_t
    let name: String
    let bundleIdentifier: String
    let cpuPercent: Double          // 单核口径百分比（例如 42.5% 或多核并发 185.0%）
    let processCount: Int
    let icon: NSImage

    var formattedPercent: String {
        if cpuPercent >= 100.0 {
            return String(format: "%.0f%%", cpuPercent)
        }
        return String(format: "%.1f%%", cpuPercent)
    }

    static func == (lhs: CPUAppConsumer, rhs: CPUAppConsumer) -> Bool {
        lhs.id == rhs.id
            && lhs.pid == rhs.pid
            && abs(lhs.cpuPercent - rhs.cpuPercent) < 0.05
            && lhs.processCount == rhs.processCount
    }
}

/// 全机 CPU 占用率、用户/系统态拆分、系统平均负载与 Top 3 耗 CPU 应用快照
struct SystemCPUSnapshot: Equatable {
    let totalUsageRatio: Double     // 0.0 ... 1.0（全机总占用比）
    let userUsageRatio: Double      // 0.0 ... 1.0
    let systemUsageRatio: Double    // 0.0 ... 1.0
    let idleUsageRatio: Double      // 0.0 ... 1.0
    let logicalCoreCount: Int
    let loadAverage1m: Double
    let loadAverage5m: Double
    let chipName: String
    let loadLevel: CPULoadLevel
    let topConsumers: [CPUAppConsumer]
    let updatedAt: Date

    var totalPercentageInt: Int {
        Int((min(1.0, max(0.0, totalUsageRatio)) * 100.0).rounded())
    }

    var userPercentageInt: Int {
        Int((min(1.0, max(0.0, userUsageRatio)) * 100.0).rounded())
    }

    var systemPercentageInt: Int {
        Int((min(1.0, max(0.0, systemUsageRatio)) * 100.0).rounded())
    }

    static let empty = SystemCPUSnapshot(
        totalUsageRatio: 0,
        userUsageRatio: 0,
        systemUsageRatio: 0,
        idleUsageRatio: 1,
        logicalCoreCount: max(1, ProcessInfo.processInfo.activeProcessorCount),
        loadAverage1m: 0,
        loadAverage5m: 0,
        chipName: CPUUsageMonitor.queryChipBrandName(),
        loadLevel: .normal,
        topConsumers: [],
        updatedAt: .distantPast
    )
}

/// 高 CPU 负载时的只读优化建议（绝不自动结束进程）
struct CPUOptimizationAdvice: Equatable {
    let loadLevel: CPULoadLevel
    let headline: String
    let detail: String
    let safetyNotice: String
}

/// CPU 原始累计时间片计数（用于两次采样计算精确增量占用率）
struct RawCPUTicks: Equatable, Sendable {
    let user: UInt64
    let system: UInt64
    let idle: UInt64
    let nice: UInt64
}

/// 基于 Darwin `host_statistics(HOST_CPU_LOAD_INFO)` 与 `proc_pid_rusage` 的轻量级实时 CPU 监控引擎
@MainActor
final class CPUUsageMonitor: ObservableObject {

    private static let showCPUInMenuBarKey = "MacAppCleaner.MenuBarShowCPUPercent"

    @Published private(set) var snapshot: SystemCPUSnapshot = .empty
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var quittingAppID: String? = nil
    @Published private(set) var pendingQuitConsumer: CPUAppConsumer? = nil
    @Published private(set) var lastQuitFeedback: String? = nil
    @Published private(set) var lastFeedbackIsWarning: Bool = false

    @Published var showCPUPercentInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showCPUPercentInMenuBar, forKey: Self.showCPUInMenuBarKey)
            reconfigurePollingTimer()
            if showCPUPercentInMenuBar {
                refreshAsync(includeTopProcesses: false)
            }
        }
    }

    private var periodicTimer: Timer?
    private var lastRawTicks: RawCPUTicks?
    private var activeObserversCount: Int = 0

    /// 当前高 CPU 负载优化建议（负载平稳时为 nil）
    var optimizationAdvice: CPUOptimizationAdvice? {
        Self.buildOptimizationAdvice(for: snapshot)
    }

    init() {
        if UserDefaults.standard.object(forKey: Self.showCPUInMenuBarKey) == nil {
            self.showCPUPercentInMenuBar = false
        } else {
            self.showCPUPercentInMenuBar = UserDefaults.standard.bool(forKey: Self.showCPUInMenuBarKey)
        }

        // 启动时先记录首帧 tick 基准，避免阻塞启动；仅在需要展示时按需启动定时器实现零无效唤醒
        self.lastRawTicks = Self.readRawHostCPUTicks()
        self.snapshot = Self.buildSnapshot(
            previousTicks: nil,
            currentTicks: self.lastRawTicks,
            topConsumers: []
        )
        reconfigurePollingTimer()
        if showCPUPercentInMenuBar {
            refreshAsync(includeTopProcesses: false)
        }
    }

    /// 视图可见时开启高频观察（菜单栏弹窗或守护页打开期间）
    func beginActiveObservation() {
        activeObserversCount += 1
        reconfigurePollingTimer()
    }

    /// 视图不可见时结束高频观察（若状态栏也未开启 CPU %，自动完全停表省电）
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
            interval = 3.5
            tolerance = 0.6
        } else if showCPUPercentInMenuBar {
            interval = 5.0
            tolerance = 1.5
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

    /// 异步刷新系统 CPU 占用率与（按需）Top 3 耗 CPU 应用列表
    func refreshAsync(includeTopProcesses: Bool = true) {
        guard !isRefreshing else { return }
        isRefreshing = true

        let prevTicks = lastRawTicks
        let previousTop = snapshot.topConsumers
        let candidates = includeTopProcesses ? Self.collectEligibleRegularAppCandidates() : []

        Task.detached(priority: .utility) { [weak self] in
            if includeTopProcesses {
                let startTicks = Self.readRawHostCPUTicks()
                let t0 = DispatchTime.now().uptimeNanoseconds
                let sample1 = Self.captureProcessCPUTimes(for: candidates)

                try? await Task.sleep(nanoseconds: 350_000_000)

                let endTicks = Self.readRawHostCPUTicks()
                let t1 = DispatchTime.now().uptimeNanoseconds
                let sample2 = Self.captureProcessCPUTimes(for: candidates)

                let elapsedNS = max(1_000_000, t1 &- t0)
                let topThree = Self.computeTopCPUConsumers(
                    candidates: candidates,
                    sample1: sample1,
                    sample2: sample2,
                    elapsedNanoseconds: elapsedNS,
                    maxCount: 3
                )
                let snap = Self.buildSnapshot(
                    previousTicks: startTicks ?? prevTicks,
                    currentTicks: endTicks,
                    topConsumers: topThree
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.lastRawTicks = endTicks
                    self.snapshot = snap
                    self.reconcilePendingQuitWithRunningApps()
                    self.isRefreshing = false
                }
            } else {
                var baseTicks = prevTicks
                if baseTicks == nil {
                    baseTicks = Self.readRawHostCPUTicks()
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                let nowTicks = Self.readRawHostCPUTicks()
                let snap = Self.buildSnapshot(
                    previousTicks: baseTicks,
                    currentTicks: nowTicks,
                    topConsumers: previousTop
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.lastRawTicks = nowTicks
                    self.snapshot = snap
                    self.isRefreshing = false
                }
            }
        }
    }

    // MARK: - 显式「先确认、后温和退出」防数据丢失流程

    func requestGentleQuitConfirmation(_ consumer: CPUAppConsumer) {
        guard quittingAppID == nil else { return }
        guard MemoryPressureMonitor.isSafeToOfferGentleQuit(
            bundleIdentifier: consumer.bundleIdentifier,
            isRegularActivationPolicy: true,
            selfPID: ProcessInfo.processInfo.processIdentifier,
            targetPID: consumer.pid
        ) else {
            return
        }
        pendingQuitConsumer = consumer
    }

    func cancelPendingQuitConfirmation() {
        pendingQuitConsumer = nil
    }

    func bringAppToFrontForCheck(_ consumer: CPUAppConsumer) {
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

    func confirmAndExecutePendingQuit() {
        guard quittingAppID == nil, let consumer = pendingQuitConsumer else { return }
        pendingQuitConsumer = nil

        guard MemoryPressureMonitor.isSafeToOfferGentleQuit(
            bundleIdentifier: consumer.bundleIdentifier,
            isRegularActivationPolicy: true,
            selfPID: ProcessInfo.processInfo.processIdentifier,
            targetPID: consumer.pid
        ) else {
            return
        }

        let targetApp = NSWorkspace.shared.runningApplications.first { app in
            if app.processIdentifier == consumer.pid { return true }
            if !consumer.bundleIdentifier.isEmpty,
               app.bundleIdentifier?.lowercased() == consumer.bundleIdentifier.lowercased() {
                return true
            }
            return false
        }

        guard let targetApp else {
            refreshAsync(includeTopProcesses: true)
            return
        }

        quittingAppID = consumer.id
        lastQuitFeedback = nil
        lastFeedbackIsWarning = false
        _ = targetApp.terminate()

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self else { return }

            if !targetApp.isTerminated {
                _ = targetApp.activate()
                try? await Task.sleep(nanoseconds: 650_000_000)
            }

            self.quittingAppID = nil
            if targetApp.isTerminated {
                self.lastFeedbackIsWarning = false
                self.lastQuitFeedback = "已温和退出「\(consumer.name)」（原占 CPU \(consumer.formattedPercent)）"
            } else {
                self.lastFeedbackIsWarning = true
                self.lastQuitFeedback = "已向「\(consumer.name)」发送温和退出请求，若有未保存文档请在应用窗口确认保存"
            }
            self.refreshAsync(includeTopProcesses: true)
        }
    }

    private func reconcilePendingQuitWithRunningApps() {
        guard let target = pendingQuitConsumer else { return }
        let stillRunning = NSWorkspace.shared.runningApplications.contains {
            $0.processIdentifier == target.pid
                || (!target.bundleIdentifier.isEmpty
                    && $0.bundleIdentifier?.lowercased() == target.bundleIdentifier.lowercased())
        }
        if !stillRunning {
            pendingQuitConsumer = nil
        }
    }

    // MARK: - 纯函数计算与分级（供 SelfTestRunner 回归单测）

    nonisolated static func computeUsageRatios(
        previous: RawCPUTicks,
        current: RawCPUTicks
    ) -> (total: Double, user: Double, system: Double, idle: Double) {
        let dUser = current.user >= previous.user ? (current.user - previous.user) : 0
        let dNice = current.nice >= previous.nice ? (current.nice - previous.nice) : 0
        let dSys = current.system >= previous.system ? (current.system - previous.system) : 0
        let dIdle = current.idle >= previous.idle ? (current.idle - previous.idle) : 0
        let totalTicks = dUser + dNice + dSys + dIdle
        guard totalTicks > 0 else {
            return (0, 0, 0, 1)
        }

        let userRatio = Double(dUser + dNice) / Double(totalTicks)
        let sysRatio = Double(dSys) / Double(totalTicks)
        let idleRatio = Double(dIdle) / Double(totalTicks)
        let usedRatio = min(1.0, max(0.0, userRatio + sysRatio))
        return (usedRatio, userRatio, sysRatio, idleRatio)
    }

    nonisolated static func evaluateLoadLevel(
        totalUsageRatio: Double,
        loadAverage1m: Double,
        logicalCoreCount: Int
    ) -> CPULoadLevel {
        let normalizedLoad = logicalCoreCount > 0 ? (loadAverage1m / Double(logicalCoreCount)) : 0
        if totalUsageRatio >= 0.85 || normalizedLoad >= 1.5 {
            return .high
        }
        if totalUsageRatio >= 0.65 || normalizedLoad >= 1.0 {
            return .elevated
        }
        return .normal
    }

    nonisolated static func buildOptimizationAdvice(for snapshot: SystemCPUSnapshot) -> CPUOptimizationAdvice? {
        guard snapshot.loadLevel != .normal else { return nil }

        let headline = snapshot.loadLevel == .high
            ? "CPU 持续高载（\(snapshot.totalPercentageInt)%）· 建议排查高耗电任务"
            : "CPU 负载偏高（\(snapshot.totalPercentageInt)%）· 优化建议"

        let detail: String
        if let top1 = snapshot.topConsumers.first, top1.cpuPercent >= 15.0 {
            detail = "「\(top1.name)」当前占用 CPU \(top1.formattedPercent)；请先确认是否正在编译、渲染或运行失控网页脚本，保存进度后再决定是否温和退出。"
        } else {
            detail = "当前高负载主要来自后台索引或系统任务（1 分钟负载 \(String(format: "%.2f", snapshot.loadAverage1m))）；建议等待片刻或在「活动监视器」核对。"
        }

        return CPUOptimizationAdvice(
            loadLevel: snapshot.loadLevel,
            headline: headline,
            detail: detail,
            safetyNotice: "退出高负载应用前必须经你确认，绝不自动中断正在进行的工作。"
        )
    }

    // MARK: - 底层 Darwin Mach CPU 与进程时间片采样

    nonisolated static func readRawHostCPUTicks() -> RawCPUTicks? {
        let hostPort = mach_host_self()
        defer {
            mach_port_deallocate(mach_task_self_, hostPort)
        }

        var cpuInfo = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &cpuInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        return RawCPUTicks(
            user: UInt64(cpuInfo.cpu_ticks.0),
            system: UInt64(cpuInfo.cpu_ticks.1),
            idle: UInt64(cpuInfo.cpu_ticks.2),
            nice: UInt64(cpuInfo.cpu_ticks.3)
        )
    }

    nonisolated static func queryChipBrandName() -> String {
        var size: size_t = 0
        if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 {
            var buf = [CChar](repeating: 0, count: size)
            if sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 {
                let raw = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    return raw
                }
            }
        }
        return HostCPUArchitecture.current.chipDisplayName
    }

    nonisolated static func buildSnapshot(
        previousTicks: RawCPUTicks?,
        currentTicks: RawCPUTicks?,
        topConsumers: [CPUAppConsumer]
    ) -> SystemCPUSnapshot {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        var avgs = [Double](repeating: 0, count: 3)
        _ = getloadavg(&avgs, 3)

        let ratios: (total: Double, user: Double, system: Double, idle: Double)
        if let prev = previousTicks, let cur = currentTicks {
            ratios = computeUsageRatios(previous: prev, current: cur)
        } else {
            ratios = (0, 0, 0, 1)
        }

        let level = evaluateLoadLevel(
            totalUsageRatio: ratios.total,
            loadAverage1m: avgs[0],
            logicalCoreCount: cores
        )

        return SystemCPUSnapshot(
            totalUsageRatio: ratios.total,
            userUsageRatio: ratios.user,
            systemUsageRatio: ratios.system,
            idleUsageRatio: ratios.idle,
            logicalCoreCount: cores,
            loadAverage1m: avgs[0],
            loadAverage5m: avgs[1],
            chipName: queryChipBrandName(),
            loadLevel: level,
            topConsumers: topConsumers,
            updatedAt: Date()
        )
    }

    private struct RunningRegularAppCandidate: Sendable {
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
            guard MemoryPressureMonitor.isSafeToOfferGentleQuit(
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

    private struct ProcessCPUSample: Sendable {
        let cpuTimeNSByAppIndex: [UInt64]
        let procCountByAppIndex: [Int]
    }

    nonisolated private static let machTimebaseScale: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(max(1, info.numer)), UInt64(max(1, info.denom)))
    }()

    nonisolated private static func captureProcessCPUTimes(for candidates: [RunningRegularAppCandidate]) -> ProcessCPUSample {
        var cpuTimeByIdx = [UInt64](repeating: 0, count: candidates.count)
        var procCountByIdx = [Int](repeating: 0, count: candidates.count)
        guard !candidates.isEmpty else {
            return ProcessCPUSample(cpuTimeNSByAppIndex: cpuTimeByIdx, procCountByAppIndex: procCountByIdx)
        }

        let estimatedCount = max(512, Int(proc_listallpids(nil, 0)) + 64)
        var pids = [pid_t](repeating: 0, count: estimatedCount)
        let written = pids.withUnsafeMutableBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return 0 }
            return proc_listallpids(base, Int32(rawBuf.count))
        }
        guard written > 0 else {
            return ProcessCPUSample(cpuTimeNSByAppIndex: cpuTimeByIdx, procCountByAppIndex: procCountByIdx)
        }

        let slotLimit = min(pids.count, Int(written))
        var pidToIdx: [pid_t: Int] = [:]
        for (idx, cand) in candidates.enumerated() {
            pidToIdx[cand.rootPID] = idx
        }

        let pathBufferLen = UInt32(4 * MAXPATHLEN)
        var pathBuf = [CChar](repeating: 0, count: Int(pathBufferLen))
        let scale = machTimebaseScale

        for i in 0..<slotLimit {
            let pid = pids[i]
            guard pid > 0 else { continue }

            var matchedIdx: Int? = pidToIdx[pid]
            if matchedIdx == nil {
                let pathLen = proc_pidpath(pid, &pathBuf, pathBufferLen)
                if pathLen > 0 {
                    let execPath = String(cString: pathBuf)
                    // 快速剪枝 macOS 系统守护进程（跳过约 75%~80% 的非第三方前台应用子进程，降低 CPU 采样开销）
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
            var rusage = rusage_info_v4()
            let kr = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
                let rawPtr = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self)
                return proc_pid_rusage(pid, RUSAGE_INFO_V4, rawPtr)
            }
            if kr == 0 {
                let totalMachUnits = rusage.ri_user_time &+ rusage.ri_system_time
                let totalNS = (totalMachUnits / scale.denom) &* scale.numer
                cpuTimeByIdx[appIdx] &+= totalNS
                procCountByIdx[appIdx] += 1
            }
        }

        return ProcessCPUSample(cpuTimeNSByAppIndex: cpuTimeByIdx, procCountByAppIndex: procCountByIdx)
    }

    nonisolated private static func computeTopCPUConsumers(
        candidates: [RunningRegularAppCandidate],
        sample1: ProcessCPUSample,
        sample2: ProcessCPUSample,
        elapsedNanoseconds: UInt64,
        maxCount: Int
    ) -> [CPUAppConsumer] {
        guard !candidates.isEmpty, elapsedNanoseconds > 0 else { return [] }
        let elapsedDouble = Double(elapsedNanoseconds)
        var consumers: [CPUAppConsumer] = []

        for (idx, cand) in candidates.enumerated() {
            let t1 = sample1.cpuTimeNSByAppIndex[idx]
            let t2 = sample2.cpuTimeNSByAppIndex[idx]
            guard t2 > t1 else { continue }
            let deltaNS = Double(t2 - t1)
            let pct = (deltaNS / elapsedDouble) * 100.0
            guard pct >= 0.5 else { continue }

            consumers.append(
                CPUAppConsumer(
                    id: cand.id,
                    pid: cand.rootPID,
                    name: cand.name,
                    bundleIdentifier: cand.bundleIdentifier,
                    cpuPercent: pct,
                    processCount: max(1, sample2.procCountByAppIndex[idx]),
                    icon: cand.icon
                )
            )
        }

        consumers.sort { $0.cpuPercent > $1.cpuPercent }
        return Array(consumers.prefix(maxCount))
    }
}
