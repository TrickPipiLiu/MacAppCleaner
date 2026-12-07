import Foundation
import Darwin

/// 系统资源礼让与有界并发调度器
/// 1. 使用 Darwin 原生 `setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)` 对重型扫描线程启用磁盘 I/O 降权，
///    确保磁盘繁忙时 macOS 内核永远优先保障前台应用（IDE、浏览器、音视频、Docker 等）的读写响应；
/// 2. 采用动态抢占式有界 Worker 池替代无上限 `DispatchQueue.concurrentPerform`，严格限制最大并发线程数，
///    避免多核 CPU 满载抢占与嵌套并发导致的线程超订阅（Thread Oversubscription）。
enum SystemResourceThrottle {

    /// 默认扫描最大并发度：始终保留至少一半 CPU 核心给系统和其他运行中的软件（范围 2...4）
    static var recommendedScanConcurrency: Int {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        return min(4, max(2, cores / 2))
    }

    /// 在当前线程临时启用 Darwin 磁盘 I/O 礼让策略（`IOPOL_THROTTLE`），退出作用域时自动恢复原策略
    static func withDiskIOThrottle<T>(_ body: () throws -> T) rethrows -> T {
        let previous = getiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)
        defer {
            if previous >= 0 {
                _ = setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, previous)
            }
        }
        return try body()
    }

    /// 有界并发循环（支持动态负载均衡与可选磁盘 I/O 礼让，零信号量阻塞、零线程爆炸）
    static func parallelForEach(
        count: Int,
        maxConcurrency: Int = recommendedScanConcurrency,
        throttleDiskIO: Bool = true,
        _ work: (Int) -> Void
    ) {
        guard count > 0 else { return }

        let workers = min(count, max(1, maxConcurrency))
        if workers == 1 {
            if throttleDiskIO {
                withDiskIOThrottle {
                    for i in 0..<count {
                        work(i)
                    }
                }
            } else {
                for i in 0..<count {
                    work(i)
                }
            }
            return
        }

        let counterLock = NSLock()
        var nextIndex = 0

        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            if throttleDiskIO {
                withDiskIOThrottle {
                    while true {
                        counterLock.lock()
                        let idx = nextIndex
                        nextIndex += 1
                        counterLock.unlock()
                        if idx >= count { break }
                        work(idx)
                    }
                }
            } else {
                while true {
                    counterLock.lock()
                    let idx = nextIndex
                    nextIndex += 1
                    counterLock.unlock()
                    if idx >= count { break }
                    work(idx)
                }
            }
        }
    }
}
