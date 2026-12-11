import Foundation
import AppKit
import Darwin

/// 纯原生自动/手动检查更新 + 后台静默下载校验暂存 + 用户一键重启原子替换引擎（零第三方依赖）
@MainActor
final class AppUpdateChecker: ObservableObject {
    static let shared = AppUpdateChecker()

    nonisolated static let expectedBundleIdentifier = AppUpdateSecurity.expectedBundleIdentifier
    nonisolated static let releasesPageURL = AppUpdateSecurity.releasesPageURL
    nonisolated static let latestReleaseAPIURL = AppUpdateSecurity.latestReleaseAPIURL
    nonisolated static let tempDirectoryPrefix = AppUpdateSecurity.tempDirectoryPrefix

    nonisolated static let autoCheckIntervalSeconds: TimeInterval = 2 * 60 * 60
    nonisolated static let launchDelayNanoseconds: UInt64 = 8_000_000_000
    nonisolated static let upToDateResetNanoseconds: UInt64 = 3_000_000_000

    private static let autoCheckEnabledKey = "MacAppCleaner.Update.AutoCheckEnabled"
    private static let lastCheckTimestampKey = "MacAppCleaner.Update.LastCheckTimestamp"
    private static let skippedVersionKey = "MacAppCleaner.Update.SkippedVersion"

    @Published private(set) var status: AppUpdateStatus = .idle
    @Published var signingStatus: AppSigningPersistenceStatus = .unknown
    @Published var autoCheckEnabled: Bool {
        didSet {
            userDefaults.set(autoCheckEnabled, forKey: Self.autoCheckEnabledKey)
            if autoCheckEnabled {
                ensurePeriodicTimerRunning()
            } else {
                periodicTimer?.invalidate()
                periodicTimer = nil
            }
        }
    }

    /// 供外部（如单实例 flock 锁）在调用 NSApplication.shared.terminate(nil) 前提前释放资源的钩子
    var onBeforeRelaunchTerminate: (() -> Void)?

    private let userDefaults: UserDefaults
    private var stagedUpdate: StagedUpdateInfo? = nil
    private var periodicTimer: Timer?
    private var delayedLaunchTask: Task<Void, Never>?
    private var upToDateResetTask: Task<Void, Never>?
    private var activePipelineTask: Task<Void, Never>?
    private var activeDownloadSession: AppUpdateDownloadSession?
    private var activeDownloadVersion: String?
    private var activeDownloadIsSilent: Bool = true
    private var isStarted: Bool = false

    private init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if userDefaults.object(forKey: Self.autoCheckEnabledKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = userDefaults.bool(forKey: Self.autoCheckEnabledKey)
        }
        AppUpdateSecurity.cleanupStaleUpdateDirectories()
        refreshSigningPersistenceStatusAsync()
    }

    // MARK: - 版本与环境检测（保留 scripts/release.sh 正则匹配格式）

    var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "1.5.1"
    }

    var currentBuildString: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "9"
    }

    var formattedVersionLabel: String {
        "v\(currentVersionString) (\(currentBuildString))"
    }

    var selfReplaceCapability: SelfReplaceCapability {
        AppUpdateSecurity.evaluateSelfReplaceCapability(bundleURL: Bundle.main.bundleURL)
    }

    var canSelfReplaceCurrentBundle: Bool {
        selfReplaceCapability.canSelfReplace
    }

    var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    var lastUpdateCheckTimestamp: TimeInterval {
        get { userDefaults.double(forKey: Self.lastCheckTimestampKey) }
        set { userDefaults.set(newValue, forKey: Self.lastCheckTimestampKey) }
    }

    var skippedUpdateVersion: String? {
        userDefaults.string(forKey: Self.skippedVersionKey)?.nilIfEmpty
    }

    var skippedVersion: String? { skippedUpdateVersion }

    // MARK: - 由单一 status 派生的视图便捷属性

    var isChecking: Bool {
        if case .checking = status { return true }
        return false
    }

    var isUpdating: Bool {
        switch status {
        case .downloading(_, _, let silent), .verifying(_, _, let silent):
            return !silent
        case .installing:
            return true
        default:
            return false
        }
    }

    var isPreDownloading: Bool {
        switch status {
        case .downloading(_, _, let silent), .verifying(_, _, let silent):
            return silent
        default:
            return false
        }
    }

    var isReadyToRestart: Bool {
        if case .readyToRestart = status { return true }
        return false
    }

    var hasAvailableUpdate: Bool {
        availableUpdate != nil
    }

    var availableUpdate: AppReleaseInfo? {
        status.activeRelease
    }

    var downloadProgress: Double {
        switch status {
        case .downloading(_, let progress, _):
            return progress
        case .verifying, .readyToRestart, .installing:
            return 1.0
        default:
            return 0
        }
    }

    var updateStageText: String? {
        switch status {
        case .checking:
            return "正在检查更新…"
        case .upToDate(let version):
            return "已是最新 v\(version)"
        case .downloading(let release, let progress, let silent):
            let pct = Int((progress * 100).rounded())
            return silent ? "后台下载 v\(release.version)（\(pct)%）" : "正在下载 v\(release.version)（\(pct)%）"
        case .verifying(let release, let stage, _):
            return "正在校验 v\(release.version)：\(stage)"
        case .readyToRestart(let release):
            return "v\(release.version) 已就绪，可一键重启更新"
        case .installing(let version):
            return "正在应用 v\(version) 并重启…"
        case .available(let release):
            return "发现新版本 v\(release.version)"
        case .failed(let message, _):
            return message
        case .idle:
            return nil
        }
    }

    var lastStatusText: String? { updateStageText }

    // MARK: - 生命周期：start / stop

    func start() {
        guard !isStarted else { return }
        isStarted = true
        guard autoCheckEnabled else { return }

        ensurePeriodicTimerRunning()
        delayedLaunchTask?.cancel()
        delayedLaunchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.launchDelayNanoseconds)
            guard !Task.isCancelled, let self, self.autoCheckEnabled else { return }
            await self.checkForUpdatesIfDue()
        }
    }

    func stop() {
        isStarted = false
        delayedLaunchTask?.cancel()
        delayedLaunchTask = nil
        upToDateResetTask?.cancel()
        upToDateResetTask = nil
        periodicTimer?.invalidate()
        periodicTimer = nil
        cancelActiveDownload()
    }

    func scheduleAutomaticCheckIfNeeded() {
        start()
    }

    private func ensurePeriodicTimerRunning() {
        guard periodicTimer == nil else { return }
        let timer = Timer(timeInterval: Self.autoCheckIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.autoCheckEnabled else { return }
                await self.checkForUpdatesIfDue()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        periodicTimer = timer
    }

    nonisolated static func isCheckDue(
        lastCheckTimestamp: TimeInterval,
        now: Date = Date(),
        interval: TimeInterval = autoCheckIntervalSeconds
    ) -> Bool {
        guard lastCheckTimestamp > 0 else { return true }
        return now.timeIntervalSince1970 - lastCheckTimestamp >= interval
    }

    func checkForUpdatesIfDue(now: Date = Date()) async {
        guard autoCheckEnabled else { return }
        guard Self.isCheckDue(lastCheckTimestamp: lastUpdateCheckTimestamp, now: now) else { return }
        await checkForUpdates(userInitiated: false)
    }

    // MARK: - 跳过版本与状态清理

    func skipVersion(_ version: String) {
        let normalized = AppUpdateSecurity.normalizeVersionString(version)
        userDefaults.set(normalized, forKey: Self.skippedVersionKey)
        cancelActiveDownload()
        clearStagedUpdate(deleteFiles: true)
        status = .idle
    }

    func clearSkippedVersion() {
        userDefaults.removeObject(forKey: Self.skippedVersionKey)
    }

    func dismissInlineBanner() {
        switch status {
        case .failed, .upToDate, .available:
            status = .idle
        case .readyToRestart:
            // 仅收起状态条时不删除已验签的暂存包，下次检查可直接秒恢复
            status = .idle
        default:
            break
        }
    }

    func cancelActiveDownload() {
        activeDownloadSession?.cancel()
        activeDownloadSession = nil
        activePipelineTask?.cancel()
        activePipelineTask = nil
        activeDownloadVersion = nil
        activeDownloadIsSilent = true

        switch status {
        case .downloading(let release, _, _), .verifying(let release, _, _):
            status = .available(release)
        default:
            break
        }
    }

    func refreshSigningPersistenceStatusAsync() {
        guard isRunningFromAppBundle else {
            signingStatus = .nonBundle
            return
        }
        let bundlePath = Bundle.main.bundleURL.path
        Task.detached(priority: .utility) {
            let info = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", bundlePath])
            let identity = AppUpdateSecurity.parseSigningIdentity(from: info.stderr + "\n" + info.stdout)
            let resolved: AppSigningPersistenceStatus
            if let authority = identity.authority {
                if AppUpdateSecurity.isAppleOfficialAuthority(authority) || identity.teamIdentifier != nil {
                    resolved = .developerID(authority)
                } else {
                    resolved = .persistentLocal(authority)
                }
            } else {
                resolved = .adHoc
            }
            await MainActor.run {
                AppUpdateChecker.shared.signingStatus = resolved
            }
        }
    }

    // MARK: - 检查更新入口

    func checkForUpdatesManually(presentAlert: Bool = false) {
        Task { [weak self] in
            guard let self else { return }
            await self.checkForUpdates(userInitiated: true)
        }
    }

    func presentAvailableUpdatePrompt() {
        guard let release = availableUpdate else {
            checkForUpdatesManually()
            return
        }
        if case .readyToRestart = status {
            applyStagedUpdateAndRestart()
        } else {
            applyStagedUpdateOrDownload(release)
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        // 避免并发重复检查或打断正在进行的安装
        switch status {
        case .checking, .installing:
            return
        case .downloading(let release, let progress, let silent):
            if userInitiated && silent {
                activeDownloadIsSilent = false
                status = .downloading(release: release, progress: progress, silent: false)
            }
            return
        case .verifying(let release, let stage, let silent):
            if userInitiated && silent {
                activeDownloadIsSilent = false
                status = .verifying(release: release, stage: stage, silent: false)
            }
            return
        default:
            break
        }

        upToDateResetTask?.cancel()
        upToDateResetTask = nil

        if userInitiated {
            status = .checking
        }

        let currentVer = currentVersionString
        let (outcome, zipURL, sha256URL) = await Self.fetchLatestRelease(currentVersion: currentVer)
        lastUpdateCheckTimestamp = Date().timeIntervalSince1970

        switch outcome {
        case .upToDate(let current, _):
            clearStagedUpdate(deleteFiles: true)
            if userInitiated {
                status = .upToDate(version: current)
                scheduleUpToDateAutoReset()
            } else {
                status = .idle
            }

        case .updateAvailable(let current, let latest, let tagName, let title, let releaseNotes, let releasePageURL, let directDownloadURL):
            let normalizedLatest = AppUpdateSecurity.normalizeVersionString(latest)
            if !userInitiated, let skipped = skippedUpdateVersion, skipped == normalizedLatest {
                status = .idle
                return
            }

            let release = AppReleaseInfo(
                tagName: tagName,
                version: latest,
                currentVersion: current,
                title: title,
                htmlURL: releasePageURL,
                zipDownloadURL: zipURL,
                sha256DownloadURL: sha256URL,
                directDownloadURL: directDownloadURL,
                releaseNotes: releaseNotes
            )

            // 若已有同版本已验签暂存包且文件存在，直接恢复 readyToRestart
            if let existing = stagedUpdate,
               existing.release.version == release.version,
               FileManager.default.fileExists(atPath: existing.stagedAppURL.path) {
                stagedUpdate = StagedUpdateInfo(
                    release: release,
                    stagedAppURL: existing.stagedAppURL,
                    stageRoot: existing.stageRoot
                )
                status = .readyToRestart(release)
                return
            }

            clearStagedUpdate(deleteFiles: true)

            if autoCheckEnabled && canSelfReplaceCurrentBundle && release.hasCompleteTrustedAutoInstallAssets {
                downloadAndStage(release, silent: !userInitiated)
            } else {
                status = .available(release)
            }

        case .noReleasePublished(let current, _):
            clearStagedUpdate(deleteFiles: true)
            if userInitiated {
                status = .upToDate(version: current)
                scheduleUpToDateAutoReset()
            } else {
                status = .idle
            }

        case .failed(_, let message, _):
            if userInitiated {
                status = .failed(message: message, release: nil)
            } else {
                // 后台静默检查失败不打扰用户
                if case .checking = status {
                    status = .idle
                }
            }
        }
    }

    private func scheduleUpToDateAutoReset() {
        upToDateResetTask?.cancel()
        upToDateResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.upToDateResetNanoseconds)
            guard !Task.isCancelled, let self else { return }
            if case .upToDate = self.status {
                self.status = .idle
            }
        }
    }

    private func clearStagedUpdate(deleteFiles: Bool) {
        if deleteFiles, let existing = stagedUpdate {
            try? FileManager.default.removeItem(at: existing.stageRoot)
        }
        stagedUpdate = nil
    }

    // MARK: - 单飞后台下载、强制 SHA-256 与多层安全校验暂存

    func downloadAndStage(_ release: AppReleaseInfo, silent: Bool) {
        // 单飞复用：如果同版本已在下载/校验中，非静默触发时直接提升为前台可见
        if activeDownloadVersion == release.version, activePipelineTask != nil {
            if !silent {
                activeDownloadIsSilent = false
                switch status {
                case .downloading(let r, let p, _):
                    status = .downloading(release: r, progress: p, silent: false)
                case .verifying(let r, let stage, _):
                    status = .verifying(release: r, stage: stage, silent: false)
                default:
                    break
                }
            }
            return
        }

        // 检查原地替换能力；不支持且用户主动触发时，优雅降级打开 Release 页面并给出清晰提示
        switch selfReplaceCapability {
        case .unsupported(let reason):
            if !silent {
                NSWorkspace.shared.open(release.htmlURL)
                status = .failed(message: reason, release: release)
            } else {
                status = .available(release)
            }
            return
        case .directWritable, .requiresAdminEscalation:
            break
        }

        // Fail-Closed：必须同时具备受信任的 .zip 与对应的 .zip.sha256
        guard let zipURL = release.zipDownloadURL,
              let sha256URL = release.sha256DownloadURL,
              AppUpdateSecurity.isTrustedGitHubReleaseURL(zipURL),
              AppUpdateSecurity.isTrustedGitHubReleaseURL(sha256URL) else {
            let reason = "该版本缺少受信任的 .zip 或 .zip.sha256 校验资产，已转为手动下载。"
            if !silent {
                NSWorkspace.shared.open(release.htmlURL)
                status = .failed(message: reason, release: release)
            } else {
                status = .available(release)
            }
            return
        }

        cancelActiveDownload()
        clearStagedUpdate(deleteFiles: true)

        activeDownloadVersion = release.version
        activeDownloadIsSilent = silent
        status = .downloading(release: release, progress: 0, silent: silent)

        let currentAppURL = Bundle.main.bundleURL
        let userAgent = "MacAppCleaner/\(currentVersionString)"

        activePipelineTask = Task { [weak self] in
            guard let self else { return }
            let stageRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(Self.tempDirectoryPrefix)\(UUID().uuidString)", isDirectory: true)

            do {
                try FileManager.default.createDirectory(
                    at: stageRoot,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                chmod(stageRoot.path, 0o700)

                let zipDestination = stageRoot.appendingPathComponent("update.zip")
                let downloadSession = AppUpdateDownloadSession(destinationURL: zipDestination) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeDownloadVersion == release.version else { return }
                        self.status = .downloading(
                            release: release,
                            progress: progress,
                            silent: self.activeDownloadIsSilent
                        )
                    }
                }
                self.activeDownloadSession = downloadSession

                _ = try await downloadSession.download(url: zipURL, userAgent: userAgent)
                try Task.checkCancellation()
                self.activeDownloadSession = nil

                self.status = .verifying(release: release, stage: "SHA-256 完整性", silent: self.activeDownloadIsSilent)
                try await Self.verifyMandatorySHA256(
                    zipURL: zipDestination,
                    sha256URL: sha256URL,
                    userAgent: userAgent
                )
                try Task.checkCancellation()

                self.status = .verifying(release: release, stage: "解压与代码签名", silent: self.activeDownloadIsSilent)
                let stagedAppURL = try await Task.detached(priority: .utility) {
                    try Self.extractVerifyAndAlignSignature(
                        zipURL: zipDestination,
                        stageRoot: stageRoot,
                        runningAppURL: currentAppURL
                    )
                }.value
                try Task.checkCancellation()

                // 校验通过后删除 .zip，仅保留已验签的 .app
                try? FileManager.default.removeItem(at: zipDestination)

                // 若下载期间用户跳过了该版本，立即清理丢弃
                if let skipped = self.skippedUpdateVersion,
                   skipped == AppUpdateSecurity.normalizeVersionString(release.version) {
                    try? FileManager.default.removeItem(at: stageRoot)
                    self.resetPipelineTracking()
                    self.status = .idle
                    return
                }

                self.stagedUpdate = StagedUpdateInfo(
                    release: release,
                    stagedAppURL: stagedAppURL,
                    stageRoot: stageRoot
                )
                self.resetPipelineTracking()
                self.status = .readyToRestart(release)
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: stageRoot)
                self.resetPipelineTracking()
            } catch {
                try? FileManager.default.removeItem(at: stageRoot)
                let wasSilent = self.activeDownloadIsSilent
                self.resetPipelineTracking()
                if wasSilent {
                    // 后台静默下载失败不弹错误条打扰，保留手动更新入口
                    self.status = .available(release)
                } else {
                    self.status = .failed(message: error.localizedDescription, release: release)
                }
            }
        }
    }

    private func resetPipelineTracking() {
        activeDownloadSession = nil
        activePipelineTask = nil
        activeDownloadVersion = nil
        activeDownloadIsSilent = true
    }

    // MARK: - 原子替换、TOCTOU 二次验签与重启

    func applyStagedUpdateOrDownload(_ release: AppReleaseInfo) {
        if let staged = stagedUpdate,
           staged.release.version == release.version,
           FileManager.default.fileExists(atPath: staged.stagedAppURL.path) {
            applyStagedUpdateAndRestart()
            return
        }
        downloadAndStage(release, silent: false)
    }

    func applyStagedUpdateAndRestart() {
        guard case .readyToRestart(let release) = status,
              let staged = stagedUpdate,
              staged.release.version == release.version,
              FileManager.default.fileExists(atPath: staged.stagedAppURL.path) else {
            if let release = availableUpdate {
                downloadAndStage(release, silent: false)
            }
            return
        }

        // 防止中断正在执行的磁盘清理或卸载操作
        if AppViewModel.shared?.isExecutingCleanup == true {
            presentBusyCleanupGuardAlert()
            return
        }

        let capability = selfReplaceCapability
        if case .unsupported(let reason) = capability {
            NSWorkspace.shared.open(release.htmlURL)
            status = .failed(message: reason, release: release)
            return
        }

        status = .installing(version: release.version)
        let currentAppURL = Bundle.main.bundleURL

        Task { [weak self] in
            guard let self else { return }
            do {
                // 二次验签：封堵后台暂存期间本地篡改窗口（TOCTOU）
                try await Task.detached(priority: .userInitiated) {
                    try Self.reverifyStagedAppBeforeSwap(
                        stagedAppURL: staged.stagedAppURL,
                        runningAppURL: currentAppURL
                    )
                }.value

                try self.launchDetachedSwapAndTerminate(
                    stagedAppURL: staged.stagedAppURL,
                    targetAppURL: currentAppURL,
                    cleanupRootDir: staged.stageRoot,
                    capability: capability
                )
            } catch {
                self.clearStagedUpdate(deleteFiles: true)
                self.status = .failed(message: error.localizedDescription, release: release)
            }
        }
    }

    // MARK: - 强制 SHA-256、解压与双轨验签实现

    private nonisolated static func verifyMandatorySHA256(
        zipURL: URL,
        sha256URL: URL,
        userAgent: String
    ) async throws {
        guard AppUpdateSecurity.isTrustedGitHubReleaseURL(sha256URL) else {
            throw UpdateInstallError.checksumMismatch("校验文件地址不在受信任的 GitHub 白名单内，已拦截安装")
        }

        let session = AppUpdateDownloadSession.makeEphemeralSession(timeoutForRequest: 20, timeoutForResource: 40)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: sha256URL)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw UpdateInstallError.checksumMismatch("下载 SHA-256 校验文件失败（HTTP \(code)），已中止安装")
        }
        guard let text = String(data: data, encoding: .utf8),
              let expectedHash = AppUpdateSecurity.parseSHA256Checksum(from: text) else {
            throw UpdateInstallError.checksumMismatch("SHA-256 校验文件格式异常（非 64 位十六进制摘要），已中止安装")
        }

        let actualHash = try await Task.detached(priority: .userInitiated) {
            try AppUpdateSecurity.computeFileSHA256(at: zipURL)
        }.value

        guard actualHash == expectedHash else {
            throw UpdateInstallError.checksumMismatch("安装包 SHA-256 完整性校验不匹配，可能已损坏或被篡改，已中止安装")
        }
    }

    private nonisolated static func reverifyStagedAppBeforeSwap(
        stagedAppURL: URL,
        runningAppURL: URL
    ) throws {
        let infoPlistURL = stagedAppURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              bundleID == expectedBundleIdentifier else {
            throw UpdateInstallError.invalidBundle("暂存安装包 Bundle Identifier 校验异常，已拦截替换")
        }

        let runningInfo = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", runningAppURL.path])
        let stagedInfo = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", stagedAppURL.path])
        let runningIdentity = AppUpdateSecurity.parseSigningIdentity(from: runningInfo.stderr + "\n" + runningInfo.stdout)
        let stagedIdentity = AppUpdateSecurity.parseSigningIdentity(from: stagedInfo.stderr + "\n" + stagedInfo.stdout)

        if case .reject(let reason) = AppUpdateSecurity.validateSigningTransition(
            running: runningIdentity,
            staged: stagedIdentity
        ) {
            throw UpdateInstallError.signatureMismatch(reason)
        }

        let verify = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", stagedAppURL.path])
        guard verify.exitCode == 0 else {
            throw UpdateInstallError.signatureMismatch("暂存安装包替换前签名复核失败：\(verify.stderr)")
        }
    }

    private nonisolated static func extractVerifyAndAlignSignature(
        zipURL: URL,
        stageRoot: URL,
        runningAppURL: URL
    ) throws -> URL {
        let extractDir = stageRoot.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(
            at: extractDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let unzipResult = AppUpdateSecurity.runTool("/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extractDir.path])
        guard unzipResult.exitCode == 0 else {
            throw UpdateInstallError.extractionFailed(unzipResult.stderr.nilIfEmpty ?? "ditto 解压失败")
        }

        guard let stagedApp = AppUpdateSecurity.findStagedAppBundle(in: extractDir) else {
            throw UpdateInstallError.invalidBundle("更新包中未找到有效的 .app 应用本体")
        }

        let infoPlistURL = stagedApp.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              bundleID == expectedBundleIdentifier else {
            throw UpdateInstallError.invalidBundle("更新包 Bundle Identifier 与当前应用不匹配，已拦截安装")
        }

        _ = AppUpdateSecurity.runTool("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedApp.path])

        let runningInfo = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", runningAppURL.path])
        let stagedInfo = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: ["-dv", "--verbose=2", stagedApp.path])
        let runningIdentity = AppUpdateSecurity.parseSigningIdentity(from: runningInfo.stderr + "\n" + runningInfo.stdout)
        let stagedIdentity = AppUpdateSecurity.parseSigningIdentity(from: stagedInfo.stderr + "\n" + stagedInfo.stdout)

        switch AppUpdateSecurity.validateSigningTransition(running: runningIdentity, staged: stagedIdentity) {
        case .keepAsIs:
            break
        case .reject(let reason):
            throw UpdateInstallError.signatureMismatch(reason)
        case .resignWithLocalAuthority(let localAuthority):
            let identities = AppUpdateSecurity.runTool("/usr/bin/security", arguments: ["find-identity", "-v", "-p", "codesigning"])
            if identities.stdout.contains("\"\(localAuthority)\"") {
                let resign = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: [
                    "--force", "--deep", "--timestamp=none", "--sign", localAuthority, stagedApp.path
                ])
                if resign.exitCode != 0 {
                    throw UpdateInstallError.signatureMismatch("使用本机证书「\(localAuthority)」对齐签名失败：\(resign.stderr)")
                }
            }
        }

        let verify = AppUpdateSecurity.runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", stagedApp.path])
        guard verify.exitCode == 0 else {
            throw UpdateInstallError.signatureMismatch("新版本代码签名完整性校验失败：\(verify.stderr)")
        }

        return stagedApp
    }

    private func launchDetachedSwapAndTerminate(
        stagedAppURL: URL,
        targetAppURL: URL,
        cleanupRootDir: URL,
        capability: SelfReplaceCapability
    ) throws {
        let parentDir = targetAppURL.deletingLastPathComponent()
        let backupURL = parentDir.appendingPathComponent(".\(targetAppURL.deletingPathExtension().lastPathComponent)-prev-\(UUID().uuidString.prefix(6)).app")
        let requiresAdmin = (capability == .requiresAdminEscalation)

        let scriptBody = AppUpdateSecurity.buildPositionalReplaceScript(
            relaunchAsUserID: requiresAdmin ? getuid() : nil
        )
        let scriptURL = cleanupRootDir.appendingPathComponent("apply_update.sh")
        try SecureFileWriter.writeAtomically(Data(scriptBody.utf8), to: scriptURL, permissions: 0o700)

        let oldPID = String(getpid())
        let positionalArgs = [
            scriptURL.path,
            oldPID,
            targetAppURL.path,
            stagedAppURL.path,
            backupURL.path,
            cleanupRootDir.path
        ]

        if !requiresAdmin {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = positionalArgs
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()

            onBeforeRelaunchTerminate?()
            NSApplication.shared.terminate(nil)
        } else {
            func sq(_ value: String) -> String {
                "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }
            let escapedArgs = positionalArgs.map(sq).joined(separator: " ")
            let cmd = "/usr/bin/nohup /bin/sh \(escapedArgs) >/dev/null 2>&1 &"
            let result = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: cmd)
            if result.succeeded {
                onBeforeRelaunchTerminate?()
                NSApplication.shared.terminate(nil)
            } else {
                throw UpdateInstallError.permissionDenied(result.errorMessage ?? "需要管理员权限才能替换 /Applications 中的应用")
            }
        }
    }

    // MARK: - 网络请求（统一 .ephemeral）

    private nonisolated static func fetchLatestRelease(currentVersion: String) async -> (UpdateCheckOutcome, URL?, URL?) {
        let session = AppUpdateDownloadSession.makeEphemeralSession(timeoutForRequest: 12, timeoutForResource: 20)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacAppCleaner/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return (.failed(current: currentVersion, message: "未收到有效的网络响应，请稍后重试。", releasesPageURL: releasesPageURL), nil, nil)
            }

            if http.statusCode == 404 {
                return (.noReleasePublished(current: currentVersion, releasesPageURL: releasesPageURL), nil, nil)
            }
            if http.statusCode == 403 {
                return (.failed(current: currentVersion, message: "GitHub API 暂时限流，可直接打开发布页查看最新版本。", releasesPageURL: releasesPageURL), nil, nil)
            }
            guard (200...299).contains(http.statusCode) else {
                return (.failed(current: currentVersion, message: "更新服务器返回状态码 \(http.statusCode)，请稍后重试。", releasesPageURL: releasesPageURL), nil, nil)
            }

            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            let outcome = AppUpdateSecurity.evaluateRelease(currentVersion: currentVersion, payload: payload)
            let zipURL = AppUpdateSecurity.pickAutoInstallZipURL(from: payload.assets)
            let sha256URL = AppUpdateSecurity.pickAutoInstallSHA256URL(from: payload.assets, matchingZipURL: zipURL)
            return (outcome, zipURL, sha256URL)
        } catch {
            return (.failed(current: currentVersion, message: "无法连接 GitHub 检查更新（\(error.localizedDescription)）。", releasesPageURL: releasesPageURL), nil, nil)
        }
    }

    private func presentBusyCleanupGuardAlert() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "当前正在执行清理任务"
        alert.informativeText = "为避免中断正在进行的文件移入废纸篓操作，请等待当前清理完成后再点击「立即重启更新」。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    // MARK: - 静态转发接口（兼容现有测试与调用方）

    nonisolated static func cleanupStaleUpdateDirectories(in directory: URL = FileManager.default.temporaryDirectory) {
        AppUpdateSecurity.cleanupStaleUpdateDirectories(in: directory)
    }

    nonisolated static func normalizeVersionString(_ raw: String) -> String {
        AppUpdateSecurity.normalizeVersionString(raw)
    }

    nonisolated static func findStagedAppBundle(in extractDir: URL) -> URL? {
        AppUpdateSecurity.findStagedAppBundle(in: extractDir)
    }

    nonisolated static func isTrustedGitHubReleaseURL(_ url: URL) -> Bool {
        AppUpdateSecurity.isTrustedGitHubReleaseURL(url)
    }

    nonisolated static func isAllowedDownloadURL(_ url: URL) -> Bool {
        AppUpdateSecurity.isTrustedGitHubReleaseURL(url)
    }

    nonisolated static func isAppleOfficialAuthority(_ authority: String) -> Bool {
        AppUpdateSecurity.isAppleOfficialAuthority(authority)
    }

    nonisolated static func parseSigningAuthority(from codesignVerboseOutput: String) -> String? {
        AppUpdateSecurity.parseSigningAuthority(from: codesignVerboseOutput)
    }

    nonisolated static func parseTeamIdentifier(from codesignVerboseOutput: String) -> String? {
        AppUpdateSecurity.parseTeamIdentifier(from: codesignVerboseOutput)
    }

    nonisolated static func validateSigningTransition(
        runningAuthority: String?,
        stagedAuthority: String?
    ) -> SigningTransitionDecision {
        AppUpdateSecurity.validateSigningTransition(
            running: SigningIdentityInfo(authority: runningAuthority, teamIdentifier: nil),
            staged: SigningIdentityInfo(authority: stagedAuthority, teamIdentifier: nil)
        )
    }

    nonisolated static func validateSigningTransition(
        running: SigningIdentityInfo,
        staged: SigningIdentityInfo
    ) -> SigningTransitionDecision {
        AppUpdateSecurity.validateSigningTransition(running: running, staged: staged)
    }

    nonisolated static func evaluateRelease(
        currentVersion: String,
        payload: GitHubReleasePayload,
        fallbackReleasesURL: URL = releasesPageURL
    ) -> UpdateCheckOutcome {
        AppUpdateSecurity.evaluateRelease(
            currentVersion: currentVersion,
            payload: payload,
            fallbackReleasesURL: fallbackReleasesURL
        )
    }

    nonisolated static func pickAutoInstallZipURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        AppUpdateSecurity.pickAutoInstallZipURL(from: assets)
    }

    nonisolated static func pickAutoInstallSHA256URL(
        from assets: [GitHubReleaseAsset]?,
        matchingZipURL: URL? = nil
    ) -> URL? {
        AppUpdateSecurity.pickAutoInstallSHA256URL(from: assets, matchingZipURL: matchingZipURL)
    }

    nonisolated static func parseSHA256Checksum(from text: String) -> String? {
        AppUpdateSecurity.parseSHA256Checksum(from: text)
    }

    nonisolated static func computeFileSHA256(at fileURL: URL) throws -> String {
        try AppUpdateSecurity.computeFileSHA256(at: fileURL)
    }

    nonisolated static func summarizeReleaseNotes(_ raw: String?) -> String {
        AppUpdateSecurity.summarizeReleaseNotes(raw)
    }

    nonisolated static func buildPositionalReplaceScript(relaunchAsUserID: uid_t? = nil) -> String {
        AppUpdateSecurity.buildPositionalReplaceScript(relaunchAsUserID: relaunchAsUserID)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
