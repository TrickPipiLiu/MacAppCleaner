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

/// 基于 Darwin Mach VM (`host_statistics64`) 与 `proc_pid_rusage` 的轻量级实时内存压力与 Top 3 大户监控引擎
@MainActor
final class MemoryPressureMonitor: ObservableObject {

    private static let showMemoryInMenuBarKey = "MacAppCleaner.MenuBarShowMemoryPercent"

    /// 绝对禁止出现在「一键退出内存大户」列表中的核心桌面、终端、系统设置与本工具自身 Bundle ID（全小写）
    nonisolated static let protectedSessionBundleIDs: Set<String> = SafetyGuard.protectedRunningProcessBundleIDs.union([
        "com.apple.systempreferences",
        "com.apple.settings",
        "com.apple.activitymonitor"
    ])

    @Published private(set) var snapshot: SystemMemorySnapshot = .empty
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var quittingAppID: String? = nil
    @Published private(set) var lastQuitFeedback: String? = nil

    @Published var showMemoryPercentInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showMemoryPercentInMenuBar, forKey: Self.showMemoryInMenuBarKey)
        }
    }

    private var periodicTimer: Timer?

    init() {
        if UserDefaults.standard.object(forKey: Self.showMemoryInMenuBarKey) == nil {
            self.showMemoryPercentInMenuBar = false
        } else {
            self.showMemoryPercentInMenuBar = UserDefaults.standard.bool(forKey: Self.showMemoryInMenuBarKey)
        }

        // 启动时先毫秒级采样全机 VM 指标（不枚举全部进程，零启动延迟）
        self.snapshot = Self.querySystemMemoryMetrics(topAppCandidates: [])
        startPeriodicTimer()
    }

    private func startPeriodicTimer() {
        periodicTimer?.invalidate()
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAsync(includeTopProcesses: false)
            }
        }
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
                self.isRefreshing = false
            }
        }
    }

    /// 温和退出指定的内存大户应用（100% 仅发送标准 AppleEvent 退出信号，严禁 kill -9 / forceTerminate 以防丢失未保存文档！）
    func gentleQuitConsumer(_ consumer: MemoryAppConsumer) {
        guard quittingAppID == nil else { return }
        guard Self.isSafeToOfferGentleQuit(
            bundleIdentifier: consumer.bundleIdentifier,
            isRegularActivationPolicy: true,
            selfPID: ProcessInfo.processInfo.processIdentifier,
            targetPID: consumer.pid
        ) else {
            return
        }

        let matches = NSWorkspace.shared.runningApplications.filter { app in
            if app.processIdentifier == consumer.pid {
                return true
            }
            if !consumer.bundleIdentifier.isEmpty,
               app.bundleIdentifier?.lowercased() == consumer.bundleIdentifier.lowercased() {
                return true
            }
            return false
        }

        guard let targetApp = matches.first else {
            refreshAsync(includeTopProcesses: true)
            return
        }

        quittingAppID = consumer.id
        lastQuitFeedback = nil
        _ = targetApp.terminate()

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let self else { return }

            if !targetApp.isTerminated {
                // 若应用有未保存文档弹出「是否保存」对话框，自动将其置于前台供用户安全确认保存，绝不强杀！
                _ = targetApp.activate()
                try? await Task.sleep(nanoseconds: 650_000_000)
            }

            self.quittingAppID = nil
            if targetApp.isTerminated {
                self.lastQuitFeedback = "已温和退出「\(consumer.name)」，预计释放约 \(ByteFormatter.string(from: consumer.footprintBytes))"
            } else {
                self.lastQuitFeedback = "已向「\(consumer.name)」发送退出请求，若有未保存文档请在应用窗口确认保存"
            }
            self.refreshAsync(includeTopProcesses: true)
        }
    }

    // MARK: - 纯函数安全准入与压力分级（供 SelfTestRunner 回归单测）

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
            let icon = app.icon ?? NSWorkspace.shared.icon(forFile: stdBundlePath)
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
