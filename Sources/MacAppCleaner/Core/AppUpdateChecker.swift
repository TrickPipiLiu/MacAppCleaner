import Foundation
import AppKit

/// 轻量语义化版本解析与比对（支持 v1.4.0 / 1.4 / 1.4.0-beta.1 等常见 GitHub Tag 格式）
struct SemanticVersion: Comparable, Equatable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(parsing raw: String) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        if let dashIndex = cleaned.firstIndex(of: "-") {
            cleaned = String(cleaned[..<dashIndex])
        }
        if let plusIndex = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plusIndex])
        }

        let parts = cleaned.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else {
            return nil
        }

        let nums = parts.compactMap { $0 }
        guard nums.allSatisfy({ $0 >= 0 }) else { return nil }

        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
    }

    var displayString: String {
        "\(major).\(minor).\(patch)"
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

struct GitHubReleaseAsset: Decodable, Equatable {
    let name: String
    let browserDownloadURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

struct GitHubReleasePayload: Decodable, Equatable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let assets: [GitHubReleaseAsset]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case assets
    }
}

struct AvailableUpdateInfo: Equatable {
    let currentVersion: String
    let latestVersion: String
    let title: String
    let releaseNotes: String
    let releasePageURL: URL
    /// 支持应用内全自动下载、验签与原子替换重启的 .zip 资产地址
    let autoInstallZipURL: URL?
    /// 兜底直链（如 .dmg 或 .zip）
    let directDownloadURL: URL?
}

enum UpdateCheckOutcome: Equatable {
    case upToDate(current: String, latest: String)
    case updateAvailable(
        current: String,
        latest: String,
        title: String,
        releaseNotes: String,
        releasePageURL: URL,
        directDownloadURL: URL?
    )
    case noReleasePublished(current: String, releasesPageURL: URL)
    case failed(current: String, message: String, releasesPageURL: URL)
}

/// 高速下载委托：利用系统原生 URLSessionDownloadTask 满速下载 .zip 并实时回传进度
private final class ZipDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private let destinationURL: URL

    init(destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
    }

    func download(url: URL, userAgent: String) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        return try await withCheckedThrowingContinuation { cont in
            self.lock.lock()
            self.continuation = cont
            self.lock.unlock()
            let task = session.downloadTask(with: request)
            task.resume()
        }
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
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            onProgress(1.0)
            resumeOnce(.success(destinationURL))
        } catch {
            resumeOnce(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            resumeOnce(.failure(error))
        }
    }
}

/// 纯原生自动/手动检查更新 + 同证书免重授原子替换重启引擎（零第三方依赖）
@MainActor
final class AppUpdateChecker: ObservableObject {
    static let shared = AppUpdateChecker()

    nonisolated static let expectedBundleIdentifier = "com.trickpipiliu.MacAppCleaner"
    nonisolated static let releasesPageURL = URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases")!
    nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/TrickPipiLiu/MacAppCleaner/releases/latest")!

    private static let autoCheckEnabledKey = "MacAppCleaner.Update.AutoCheckEnabled"
    private static let lastAutoCheckTimestampKey = "MacAppCleaner.Update.LastAutoCheckTimestamp"
    private static let autoCheckIntervalSeconds: TimeInterval = 24 * 60 * 60

    @Published var isChecking: Bool = false
    @Published var isUpdating: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var updateStageText: String? = nil
    @Published var lastStatusText: String? = nil
    @Published var hasAvailableUpdate: Bool = false
    @Published var availableUpdate: AvailableUpdateInfo? = nil
    @Published var autoCheckEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: Self.autoCheckEnabledKey)
        }
    }

    private var hasScheduledLaunchCheck: Bool = false

    private init() {
        if UserDefaults.standard.object(forKey: Self.autoCheckEnabledKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = UserDefaults.standard.bool(forKey: Self.autoCheckEnabledKey)
        }
    }

    var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "1.4.0"
    }

    var currentBuildString: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "7"
    }

    var formattedVersionLabel: String {
        "v\(currentVersionString) (\(currentBuildString))"
    }

    var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    // MARK: - 纯函数逻辑（供单元测试全覆盖验证）

    nonisolated static func evaluateRelease(
        currentVersion: String,
        payload: GitHubReleasePayload,
        fallbackReleasesURL: URL = releasesPageURL
    ) -> UpdateCheckOutcome {
        let releaseURL = URL(string: payload.htmlURL) ?? fallbackReleasesURL
        let cleanLatest = payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let localSemVer = SemanticVersion(parsing: currentVersion),
              let remoteSemVer = SemanticVersion(parsing: cleanLatest) else {
            let normalizedLocal = currentVersion.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedRemote = cleanLatest.hasPrefix("v") || cleanLatest.hasPrefix("V")
                ? String(cleanLatest.dropFirst())
                : cleanLatest
            if normalizedLocal == normalizedRemote {
                return .upToDate(current: normalizedLocal, latest: normalizedRemote)
            }
            return .updateAvailable(
                current: normalizedLocal,
                latest: normalizedRemote,
                title: payload.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "新版本 \(cleanLatest)",
                releaseNotes: summarizeReleaseNotes(payload.body),
                releasePageURL: releaseURL,
                directDownloadURL: pickPreferredDownloadURL(from: payload.assets)
            )
        }

        if remoteSemVer > localSemVer {
            return .updateAvailable(
                current: localSemVer.displayString,
                latest: remoteSemVer.displayString,
                title: payload.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "MacAppCleaner v\(remoteSemVer.displayString)",
                releaseNotes: summarizeReleaseNotes(payload.body),
                releasePageURL: releaseURL,
                directDownloadURL: pickPreferredDownloadURL(from: payload.assets)
            )
        } else {
            return .upToDate(current: localSemVer.displayString, latest: remoteSemVer.displayString)
        }
    }

    /// 应用内自更新专用：优先挑选 .zip 资产（ditto 打包保留完整签名与符号链接）
    nonisolated static func pickAutoInstallZipURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        let zipAsset = assets.first { $0.name.lowercased().hasSuffix(".zip") }
        guard let rawURL = zipAsset?.browserDownloadURL else { return nil }
        return URL(string: rawURL)
    }

    nonisolated static func pickPreferredDownloadURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        let preferred = assets.first {
            let lower = $0.name.lowercased()
            return lower.hasSuffix(".zip") || lower.hasSuffix(".dmg")
        }
        guard let rawURL = preferred?.browserDownloadURL else { return nil }
        return URL(string: rawURL)
    }

    nonisolated static func summarizeReleaseNotes(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "前往 GitHub Releases 查看完整更新日志。"
        }
        if trimmed.count <= 480 {
            return trimmed
        }
        let endIdx = trimmed.index(trimmed.startIndex, offsetBy: 480)
        return String(trimmed[..<endIdx]) + "…"
    }

    /// 从 `codesign -dvv` 输出中提取首个证书签发名称（Ad-hoc 返回 nil）
    nonisolated static func parseSigningAuthority(from codesignVerboseOutput: String) -> String? {
        for rawLine in codesignVerboseOutput.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Signature=adhoc") {
                return nil
            }
            if line.hasPrefix("Authority=") {
                let authority = String(line.dropFirst("Authority=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !authority.isEmpty {
                    return authority
                }
            }
        }
        return nil
    }

    /// 生成独立脱离主进程组的原子替换与自动重启脚本（含失败自动回滚，绝不留下半成品）
    nonisolated static func buildDetachedReplaceScript(
        parentPID: Int32,
        stagedAppPath: String,
        targetAppPath: String,
        backupAppPath: String,
        cleanupRootDir: String
    ) -> String {
        func sq(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }

        return """
        #!/bin/sh
        set -eu
        PARENT_PID=\(parentPID)
        STAGED_APP=\(sq(stagedAppPath))
        TARGET_APP=\(sq(targetAppPath))
        BACKUP_APP=\(sq(backupAppPath))
        CLEANUP_DIR=\(sq(cleanupRootDir))

        # 1. 等待旧版本主进程完全退出（最长等待 15 秒）
        WAIT_COUNT=0
        while /bin/kill -0 "$PARENT_PID" 2>/dev/null; do
          WAIT_COUNT=$((WAIT_COUNT + 1))
          if [ "$WAIT_COUNT" -ge 75 ]; then
            break
          fi
          /bin/sleep 0.2
        done

        # 2. 清除隔离属性，准备原子切换
        /usr/bin/xattr -cr "$STAGED_APP" 2>/dev/null || true
        /bin/rm -rf "$BACKUP_APP" 2>/dev/null || true

        # 3. 原子备份旧版并换入新版；任意一步失败立即回滚旧版
        if [ -d "$TARGET_APP" ]; then
          /bin/mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if ! /bin/mv "$STAGED_APP" "$TARGET_APP"; then
          if [ -d "$BACKUP_APP" ]; then
            /bin/mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
          fi
          exit 1
        fi

        # 4. 清理旧备份与临时目录，重新拉起新版本
        /bin/rm -rf "$BACKUP_APP" "$CLEANUP_DIR" 2>/dev/null || true
        /usr/bin/open -n "$TARGET_APP"
        """
    }

    // MARK: - 自动静默检查（24 小时节流）

    func scheduleAutomaticCheckIfNeeded() {
        guard autoCheckEnabled, !hasScheduledLaunchCheck else { return }
        hasScheduledLaunchCheck = true

        let lastTs = UserDefaults.standard.double(forKey: Self.lastAutoCheckTimestampKey)
        let now = Date().timeIntervalSince1970
        guard (now - lastTs) >= Self.autoCheckIntervalSeconds else { return }

        Task {
            // 启动后延迟 6 秒再静默检查，避免影响冷启动与首屏扫描流畅度
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, self.autoCheckEnabled else { return }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastAutoCheckTimestampKey)
            await self.performCheck(presentAlert: false)
        }
    }

    // MARK: - 手动检查更新

    func checkForUpdatesManually(presentAlert: Bool = true) {
        guard !isChecking, !isUpdating else { return }
        Task {
            await self.performCheck(presentAlert: presentAlert)
        }
    }

    func presentAvailableUpdatePrompt() {
        guard let update = availableUpdate else {
            checkForUpdatesManually(presentAlert: true)
            return
        }
        presentUpdateDialog(update)
    }

    private func performCheck(presentAlert: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        if presentAlert {
            lastStatusText = "正在检查更新…"
        }

        let currentVer = currentVersionString
        let (outcome, zipURL) = await Self.fetchLatestRelease(currentVersion: currentVer)
        self.isChecking = false

        switch outcome {
        case .upToDate(let current, _):
            self.hasAvailableUpdate = false
            self.availableUpdate = nil
            if presentAlert {
                self.lastStatusText = "已是最新 v\(current)"
            }
        case .updateAvailable(let current, let latest, let title, let releaseNotes, let releasePageURL, let directDownloadURL):
            let info = AvailableUpdateInfo(
                currentVersion: current,
                latestVersion: latest,
                title: title,
                releaseNotes: releaseNotes,
                releasePageURL: releasePageURL,
                autoInstallZipURL: zipURL,
                directDownloadURL: directDownloadURL
            )
            self.availableUpdate = info
            self.hasAvailableUpdate = true
            self.lastStatusText = "发现新版本 v\(latest)"
        case .noReleasePublished(let current, _):
            self.hasAvailableUpdate = false
            self.availableUpdate = nil
            if presentAlert {
                self.lastStatusText = "当前 v\(current)（暂无公开 Release）"
            }
        case .failed(_, _, _):
            if presentAlert {
                self.hasAvailableUpdate = false
                self.lastStatusText = "检查失败，点击重试"
            }
        }

        if presentAlert {
            if let update = self.availableUpdate {
                self.presentUpdateDialog(update)
            } else {
                self.presentNonUpdateOutcomeAlert(outcome)
            }
        }
    }

    // MARK: - 一键后台下载、同证书免重授校验、原子替换并自动重启

    func downloadAndInstallUpdate(_ update: AvailableUpdateInfo) {
        guard !isUpdating else { return }
        guard let zipURL = update.autoInstallZipURL, isRunningFromAppBundle else {
            NSWorkspace.shared.open(update.directDownloadURL ?? update.releasePageURL)
            return
        }

        isUpdating = true
        downloadProgress = 0
        updateStageText = "正在下载 v\(update.latestVersion)…"
        lastStatusText = "正在下载更新 0%"

        let currentAppURL = Bundle.main.bundleURL
        let userAgent = "MacAppCleaner/\(currentVersionString)"

        Task { [weak self] in
            guard let self else { return }
            do {
                let stageRoot = FileManager.default.temporaryDirectory
                    .appendingPathComponent("MacAppCleaner-Update-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: stageRoot, withIntermediateDirectories: true)

                let zipDestination = stageRoot.appendingPathComponent("update.zip")
                let delegate = ZipDownloadDelegate(destinationURL: zipDestination) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.downloadProgress = progress
                        let pct = Int((progress * 100).rounded())
                        self.updateStageText = "正在下载 v\(update.latestVersion)（\(pct)%）"
                        self.lastStatusText = "正在下载更新 \(pct)%"
                    }
                }

                _ = try await delegate.download(url: zipURL, userAgent: userAgent)

                self.updateStageText = "正在解压并校验代码签名…"
                self.lastStatusText = "正在校验安装包…"

                let stagedAppURL = try await Task.detached(priority: .userInitiated) {
                    try Self.extractVerifyAndAlignSignature(
                        zipURL: zipDestination,
                        stageRoot: stageRoot,
                        runningAppURL: currentAppURL
                    )
                }.value

                self.updateStageText = "校验通过，正在重启并应用更新…"
                self.lastStatusText = "即将重启更新…"

                try Self.launchDetachedSwapAndTerminate(
                    stagedAppURL: stagedAppURL,
                    targetAppURL: currentAppURL,
                    cleanupRootDir: stageRoot
                )
            } catch {
                self.isUpdating = false
                self.downloadProgress = 0
                self.updateStageText = nil
                self.lastStatusText = "自动更新失败，点击重试"
                self.presentInstallErrorAlert(error: error, fallbackURL: update.releasePageURL)
            }
        }
    }

    private nonisolated static func extractVerifyAndAlignSignature(
        zipURL: URL,
        stageRoot: URL,
        runningAppURL: URL
    ) throws -> URL {
        let extractDir = stageRoot.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        // 1. 使用系统 ditto 解压（完整保留符号链接、可执行权限与代码签名）
        let unzipResult = runTool("/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extractDir.path])
        guard unzipResult.exitCode == 0 else {
            throw UpdateInstallError.extractionFailed(unzipResult.stderr.nilIfEmpty ?? "ditto 解压失败")
        }

        // 2. 定位解压出的 .app 目录（严禁软链接伪造）
        let contents = try FileManager.default.contentsOfDirectory(
            at: extractDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        guard let stagedApp = contents.first(where: { $0.pathExtension.lowercased() == "app" }) else {
            throw UpdateInstallError.invalidBundle("更新包中未找到 .app 应用本体")
        }
        let resourceValues = try stagedApp.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard resourceValues.isDirectory == true, resourceValues.isSymbolicLink != true else {
            throw UpdateInstallError.invalidBundle("更新包中的 .app 结构异常")
        }

        // 3. 校验 Bundle Identifier 一致性，杜绝误替换成其他软件
        let infoPlistURL = stagedApp.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              bundleID == expectedBundleIdentifier else {
            throw UpdateInstallError.invalidBundle("更新包 Bundle Identifier 与当前应用不匹配，已拦截安装")
        }

        // 4. 清除下载隔离属性
        _ = runTool("/usr/bin/xattr", arguments: ["-cr", stagedApp.path])

        // 5. TCC 免重授核心：比对当前运行应用与新下载包的签名证书身份
        let runningInfo = runTool("/usr/bin/codesign", arguments: ["-dvv", runningAppURL.path])
        let stagedInfo = runTool("/usr/bin/codesign", arguments: ["-dvv", stagedApp.path])
        let runningAuthority = parseSigningAuthority(from: runningInfo.stderr + "\n" + runningInfo.stdout)
        let stagedAuthority = parseSigningAuthority(from: stagedInfo.stderr + "\n" + stagedInfo.stdout)

        // 若当前本机应用使用本地自签证书（如 MacAppCleaner Local）运行，而远程 Release 为 Ad-hoc 或不同自签身份，
        // 且本机钥匙串持有同一张证书，则自动沿用同一证书重签新包，确保重启后 TCC 权限 100% 永久保留！
        if let runningAuthority,
           runningAuthority != stagedAuthority,
           !runningAuthority.hasPrefix("Developer ID Application:"),
           !runningAuthority.hasPrefix("Apple ") {
            let identities = runTool("/usr/bin/security", arguments: ["find-identity", "-v", "-p", "codesigning"])
            if identities.stdout.contains("\"\(runningAuthority)\"") {
                let resign = runTool("/usr/bin/codesign", arguments: [
                    "--force", "--deep", "--timestamp=none", "--sign", runningAuthority, stagedApp.path
                ])
                if resign.exitCode != 0 {
                    throw UpdateInstallError.signatureMismatch("使用本机证书「\(runningAuthority)」对齐签名失败：\(resign.stderr)")
                }
            }
        }

        // 6. 最终严格验证新包签名完整性
        let verify = runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", stagedApp.path])
        guard verify.exitCode == 0 else {
            throw UpdateInstallError.signatureMismatch("新版本代码签名完整性校验失败：\(verify.stderr)")
        }

        return stagedApp
    }

    private static func launchDetachedSwapAndTerminate(
        stagedAppURL: URL,
        targetAppURL: URL,
        cleanupRootDir: URL
    ) throws {
        let parentDir = targetAppURL.deletingLastPathComponent()
        let backupURL = parentDir.appendingPathComponent(".\(targetAppURL.deletingPathExtension().lastPathComponent)-prev-\(UUID().uuidString.prefix(6)).app")

        let scriptBody = buildDetachedReplaceScript(
            parentPID: getpid(),
            stagedAppPath: stagedAppURL.path,
            targetAppPath: targetAppURL.path,
            backupAppPath: backupURL.path,
            cleanupRootDir: cleanupRootDir.path
        )

        let scriptURL = cleanupRootDir.appendingPathComponent("apply_update.sh")
        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let isParentWritable = FileManager.default.isWritableFile(atPath: parentDir.path)
        if isParentWritable {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = [scriptURL.path]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            NSApplication.shared.terminate(nil)
        } else {
            // 当 /Applications 归属 root 不可直接写入时，通过安全提权通道后台执行替换并退出当前实例
            let escapedScript = "'" + scriptURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            let cmd = "/usr/bin/nohup /bin/sh \(escapedScript) >/dev/null 2>&1 &"
            let result = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: cmd)
            if result.succeeded {
                NSApplication.shared.terminate(nil)
            } else {
                throw UpdateInstallError.permissionDenied(result.errorMessage ?? "需要管理员权限才能替换 /Applications 中的应用")
            }
        }
    }

    // MARK: - 网络请求与系统弹窗

    private nonisolated static func fetchLatestRelease(currentVersion: String) async -> (UpdateCheckOutcome, URL?) {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacAppCleaner/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return (
                    .failed(
                        current: currentVersion,
                        message: "未收到有效的网络响应，请稍后重试。",
                        releasesPageURL: releasesPageURL
                    ),
                    nil
                )
            }

            if http.statusCode == 404 {
                return (.noReleasePublished(current: currentVersion, releasesPageURL: releasesPageURL), nil)
            }
            if http.statusCode == 403 {
                return (
                    .failed(
                        current: currentVersion,
                        message: "GitHub API 暂时限流，你可以直接打开发布页查看最新版本。",
                        releasesPageURL: releasesPageURL
                    ),
                    nil
                )
            }
            guard (200...299).contains(http.statusCode) else {
                return (
                    .failed(
                        current: currentVersion,
                        message: "更新服务器返回状态码 \(http.statusCode)，请稍后重试。",
                        releasesPageURL: releasesPageURL
                    ),
                    nil
                )
            }

            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            let outcome = evaluateRelease(currentVersion: currentVersion, payload: payload)
            let zipURL = pickAutoInstallZipURL(from: payload.assets)
            return (outcome, zipURL)
        } catch {
            return (
                .failed(
                    current: currentVersion,
                    message: "无法连接 GitHub 检查更新（\(error.localizedDescription)）。",
                    releasesPageURL: releasesPageURL
                ),
                nil
            )
        }
    }

    private func presentUpdateDialog(_ update: AvailableUpdateInfo) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "发现新版本 \(update.title)"

        let canAutoInstall = (update.autoInstallZipURL != nil && isRunningFromAppBundle)
        let hint = canAutoInstall
            ? "点击「下载并重启更新」后将自动下载、对齐当前证书签名、替换应用并重新启动，无需手动拖拽安装。"
            : "点击前往 GitHub Releases 下载最新安装包。"

        alert.informativeText = "当前版本：v\(update.currentVersion)  →  最新版本：v\(update.latestVersion)\n\(hint)\n\n\(update.releaseNotes)"

        if canAutoInstall {
            alert.addButton(withTitle: "下载并重启更新")
            alert.addButton(withTitle: "查看发布说明")
            alert.addButton(withTitle: "稍后")
        } else {
            alert.addButton(withTitle: "前往下载")
            alert.addButton(withTitle: "稍后")
        }

        let response = alert.runModal()
        if canAutoInstall {
            if response == .alertFirstButtonReturn {
                downloadAndInstallUpdate(update)
            } else if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(update.releasePageURL)
            }
        } else if response == .alertFirstButtonReturn {
            NSWorkspace.shared.open(update.directDownloadURL ?? update.releasePageURL)
        }
    }

    private func presentNonUpdateOutcomeAlert(_ outcome: UpdateCheckOutcome) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()

        switch outcome {
        case .upToDate(let current, let latest):
            alert.alertStyle = .informational
            alert.messageText = "当前已是最新版本"
            alert.informativeText = "MacAppCleaner v\(current) 已是最新可用版本（远程最新：v\(latest)）。"
            alert.addButton(withTitle: "好")
            alert.runModal()

        case .noReleasePublished(let current, let releasesPageURL):
            alert.alertStyle = .informational
            alert.messageText = "暂无已发布的远程版本"
            alert.informativeText = "当前运行版本为 v\(current)。仓库尚未发布正式 GitHub Release，你可以前往仓库页面查看最新源码动态。"
            alert.addButton(withTitle: "打开发布页")
            alert.addButton(withTitle: "好")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(releasesPageURL)
            }

        case .failed(let current, let message, let releasesPageURL):
            alert.alertStyle = .warning
            alert.messageText = "检查更新失败"
            alert.informativeText = "当前版本：v\(current)\n\(message)"
            alert.addButton(withTitle: "打开发布页")
            alert.addButton(withTitle: "好")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(releasesPageURL)
            }

        case .updateAvailable:
            break
        }
    }

    private func presentInstallErrorAlert(error: Error, fallbackURL: URL) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "自动更新未能完成"
        alert.informativeText = "\(error.localizedDescription)\n\n旧版本未被改动，你可以重试或前往 GitHub Releases 手动下载。"
        alert.addButton(withTitle: "打开发布页")
        alert.addButton(withTitle: "好")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(fallbackURL)
        }
    }

    private nonisolated static func runTool(_ executablePath: String, arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            proc.waitUntilExit()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (
                proc.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }
}

private enum UpdateInstallError: LocalizedError {
    case extractionFailed(String)
    case invalidBundle(String)
    case signatureMismatch(String)
    case permissionDenied(String)

    var errorDescription: String? {
        switch self {
        case .extractionFailed(let msg): return "解压更新包失败：\(msg)"
        case .invalidBundle(let msg): return msg
        case .signatureMismatch(let msg): return msg
        case .permissionDenied(let msg): return msg
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
