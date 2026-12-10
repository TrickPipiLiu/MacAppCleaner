import Foundation
import Darwin

/// 轻量级进程归属索引器：
/// 1. 使用 `proc_listpids(PROC_ALL_PIDS, ...)` + `MemoryLayout<pid_t>.stride` 精确计算有效 PID 槽位，避免遍历无效零值；
/// 2. 直接从 `proc_pidpath` 提取最外层 `.app` 包路径并查哈希表，将进程归属匹配从 O(P × A) 降至 O(P)；
/// 3. 内置 1.5 秒短生命周期进程归属快照缓存，菜单栏同时刷新内存与 CPU 面板时共享单次内核枚举，减少约 50% 系统调用。
enum ProcessAttributionHelper {

    struct TargetApp: Sendable {
        let id: String
        let rootPID: pid_t
        let bundlePath: String
    }

    private struct CachedSnapshot {
        let capturedAtUptime: TimeInterval
        let bundlePathToPIDs: [String: [pid_t]]
    }

    private static let cacheLock = NSLock()
    private static var cachedSnapshot: CachedSnapshot?

    /// 从任意进程可执行路径中提取最外层 `.app` 应用包路径（O(1) 扫描，不依赖候选列表长度）
    static func extractOuterAppBundlePath(from execPath: String) -> String? {
        guard !execPath.isEmpty else { return nil }
        if let range = execPath.range(of: ".app/") {
            return String(execPath[..<range.upperBound].dropLast())
        }
        if execPath.hasSuffix(".app") {
            return execPath
        }
        return nil
    }

    /// 枚举当前系统全部有效 PID（精确按 `MemoryLayout<pid_t>.stride` 换算字节数，杜绝零值槽位冗余遍历）
    static func listAllActivePIDs() -> [pid_t] {
        let rawBytesEstimate = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        let pidStride = MemoryLayout<pid_t>.stride
        let estimatedCount = max(512, (Int(max(0, rawBytesEstimate)) / pidStride) + 64)

        var pids = [pid_t](repeating: 0, count: estimatedCount)
        let bytesWritten = pids.withUnsafeMutableBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return 0 }
            return proc_listpids(UInt32(PROC_ALL_PIDS), 0, base, Int32(rawBuf.count))
        }
        guard bytesWritten > 0 else { return [] }

        let validCount = min(pids.count, Int(bytesWritten) / pidStride)
        guard validCount > 0 else { return [] }
        return Array(pids[0..<validCount].filter { $0 > 0 })
    }

    /// 获取每个目标 `.app` 应用归属的全部 PID（含主进程与嵌套 Helper/Renderer 子进程）
    static func attributedPIDsByTargetIndex(
        for targets: [TargetApp],
        cacheTTLSeconds: TimeInterval = 1.5
    ) -> [[pid_t]] {
        guard !targets.isEmpty else { return [] }

        let nowUptime = ProcessInfo.processInfo.systemUptime
        var bundleToPIDs: [String: [pid_t]]?

        if cacheTTLSeconds > 0 {
            cacheLock.lock()
            if let cached = cachedSnapshot, (nowUptime - cached.capturedAtUptime) <= cacheTTLSeconds {
                bundleToPIDs = cached.bundlePathToPIDs
            }
            cacheLock.unlock()
        }

        if bundleToPIDs == nil {
            let freshMap = buildGlobalAppBundlePIDMap()
            cacheLock.lock()
            cachedSnapshot = CachedSnapshot(capturedAtUptime: nowUptime, bundlePathToPIDs: freshMap)
            cacheLock.unlock()
            bundleToPIDs = freshMap
        }

        let map = bundleToPIDs ?? [:]
        var result = Array(repeating: [pid_t](), count: targets.count)
        for (idx, target) in targets.enumerated() {
            var matched = map[target.bundlePath] ?? []
            if target.rootPID > 0 && !matched.contains(target.rootPID) {
                matched.append(target.rootPID)
            }
            result[idx] = matched
        }
        return result
    }

    /// 主动失效短时缓存（供单测或应用刚退出后需要立即重算时调用）
    static func invalidateCache() {
        cacheLock.lock()
        cachedSnapshot = nil
        cacheLock.unlock()
    }

    private static func buildGlobalAppBundlePIDMap() -> [String: [pid_t]] {
        let activePIDs = listAllActivePIDs()
        guard !activePIDs.isEmpty else { return [:] }

        let pathBufferLen = UInt32(4 * MAXPATHLEN)
        var pathBuf = [CChar](repeating: 0, count: Int(pathBufferLen))
        var bundleToPIDs: [String: [pid_t]] = [:]
        bundleToPIDs.reserveCapacity(64)

        for pid in activePIDs {
            let pathLen = proc_pidpath(pid, &pathBuf, pathBufferLen)
            guard pathLen > 0 else { continue }
            let execPath = String(cString: pathBuf)

            // 快速剪枝 macOS 系统核心守护进程（跳过绝大多数非前台第三方应用进程）
            if execPath.hasPrefix("/System/")
                || execPath.hasPrefix("/usr/")
                || execPath.hasPrefix("/sbin/")
                || execPath.hasPrefix("/bin/")
                || execPath.hasPrefix("/Library/Apple/") {
                continue
            }

            if let outerApp = extractOuterAppBundlePath(from: execPath) {
                bundleToPIDs[outerApp, default: []].append(pid)
            }
        }
        return bundleToPIDs
    }
}
