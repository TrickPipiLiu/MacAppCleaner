import Foundation

/// 统一领域 Store 协调协议：将全局横幅通知、清理执行忙态、历史记录与磁盘容量刷新收敛为单点绑定，避免 AppViewModel 重复手写多组闭包。
@MainActor
protocol CleanupCoordinatedStore: AnyObject {
    var onStatusBanner: ((StatusBanner) -> Void)? { get set }
    var onCleanupExecutingChanged: ((Bool) -> Void)? { get set }
    var onCleanupCompleted: ((CleanupExecutionResult, String) -> Void)? { get set }
    var onRefreshDisk: (() -> Void)? { get set }
}

/// 跨线程协作取消令牌，供后台扫描任务随时安全中止磁盘枚举与哈希计算
final class ScanCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
