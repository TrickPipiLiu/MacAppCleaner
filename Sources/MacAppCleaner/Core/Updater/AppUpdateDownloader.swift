import Foundation

/// 原生 `.ephemeral` 零缓存下载器：支持 NSLock 防重入回调、实时进度回传以及随时取消下载任务
final class AppUpdateDownloadSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var activeTask: URLSessionDownloadTask?
    private var isCancelled = false

    init(destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
    }

    nonisolated static func makeEphemeralSession(
        timeoutForRequest: TimeInterval = 20,
        timeoutForResource: TimeInterval = 60
    ) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutForRequest
        config.timeoutIntervalForResource = timeoutForResource
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    func download(url: URL, userAgent: String) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.requestCachePolicy = .reloadIgnoringLocalCacheData

        let createdSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer {
            takeSessionForCleanup()?.finishTasksAndInvalidate()
        }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                lock.lock()
                if isCancelled {
                    lock.unlock()
                    createdSession.invalidateAndCancel()
                    cont.resume(throwing: CancellationError())
                    return
                }
                self.session = createdSession
                self.continuation = cont
                let task = createdSession.downloadTask(with: request)
                self.activeTask = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    private func takeSessionForCleanup() -> URLSession? {
        lock.lock()
        let activeSession = session
        session = nil
        activeTask = nil
        lock.unlock()
        return activeSession
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = activeTask
        let activeSession = session
        let cont = continuation
        continuation = nil
        activeTask = nil
        session = nil
        lock.unlock()

        task?.cancel()
        activeSession?.invalidateAndCancel()
        cont?.resume(throwing: CancellationError())
    }

    private func resumeOnce(_ result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(ratio)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            resumeOnce(.failure(UpdateInstallError.downloadHTTPStatus(http.statusCode)))
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            // 在 didFinishDownloadingTo 返回前同步拷贝到独立暂存目录
            try fm.copyItem(at: location, to: destinationURL)
            onProgress(1.0)
            resumeOnce(.success(destinationURL))
        } catch {
            resumeOnce(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                resumeOnce(.failure(CancellationError()))
            } else {
                resumeOnce(.failure(error))
            }
        }
    }
}
