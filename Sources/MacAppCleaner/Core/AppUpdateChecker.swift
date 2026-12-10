import Foundation
import AppKit
import CryptoKit
import Darwin

/// 轻量语义化版本解析与比对（支持 v1.5.1 / 1.5 / 1.5.1-beta.1 等常见 GitHub Tag 格式）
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
    /// 对应的 .zip.sha256 校验文件地址（存在时强制执行 CryptoKit SHA-256 完整性校验）
    let sha256DownloadURL: URL?
    /// 兜底直链（如 .dmg 或 .zip）
    let directDownloadURL: URL?
}

struct StagedUpdateInfo: Equatable {
    let update: AvailableUpdateInfo
    let stagedAppURL: URL
    let stageRoot: URL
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

/// 签名迁移安全裁决（严禁高信任官方证书向 Ad-hoc 或陌生证书降级）
enum SigningTransitionDecision: Equatable {
    case keepAsIs
    case resignWithLocalAuthority(String)
    case reject(reason: String)
}

/// 当前应用代码签名持久度（用于向用户直观展示“更新是否免重授隐私权限”）
enum AppSigningPersistenceStatus: Equatable {
    case unknown
    case developerID(String)
    case persistentLocal(String)
    case adHoc
    case nonBundle

    var badgeText: String {
        switch self {
        case .unknown:          return "签名检测中"
        case .developerID:      return "官方签名 · 免重授"
        case .persistentLocal:  return "持久签名 · 免重授"
        case .adHoc:            return "临时签名 · 更新需重授"
        case .nonBundle:        return "开发调试运行"
        }
    }

    var isPersistent: Bool {
        switch self {
        case .developerID, .persistentLocal: return true
        default: return false
        }
    }

    var tooltip: String {
        switch self {
        case .developerID(let cert):
            return "当前应用由官方开发者证书「\(cert)」签名，后续更新永久保留系统隐私权限。"
        case .persistentLocal(let cert):
            return "当前应用由本机自签名证书「\(cert)」签名，后续本地构建或应用内重启更新均永久免重授权限。"
        case .adHoc:
            return "当前为 Ad-hoc 临时签名。在「钥匙串访问」创建名为 MacAppCleaner Local 的自签名代码签名证书并重新打包一次后，后续更新即可永久免重授权限。"
        case .nonBundle:
            return "当前以命令行二进制直接运行，非 .app 安装包环境。"
        case .unknown:
            return "正在检测当前应用的代码签名状态。"
        }
    }
}

/// 高速下载委托：利用系统原生 URLSessionDownloadTask 满速下载 .zip，校验 HTTP 状态码并实时回传进度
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
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            resumeOnce(.failure(UpdateInstallError.downloadHTTPStatus(http.statusCode)))
            return
        }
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

/// 纯原生自动/手动检查更新 + 后台静默预下载 + SHA-256/同证书免重授原子替换秒级重启引擎（零第三方依赖）
@MainActor
final class AppUpdateChecker: ObservableObject {
    static let shared = AppUpdateChecker()

    nonisolated static let expectedBundleIdentifier = "com.trickpipiliu.MacAppCleaner"
    nonisolated static let releasesPageURL = URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases")!
    nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/TrickPipiLiu/MacAppCleaner/releases/latest")!
    nonisolated static let tempDirectoryPrefix = "MacAppCleaner-Update-"

    private static let autoCheckEnabledKey = "MacAppCleaner.Update.AutoCheckEnabled"
    private static let skippedVersionKey = "MacAppCleaner.Update.SkippedVersion"
    private static let autoCheckIntervalSeconds: TimeInterval = 2 * 60 * 60

    @Published var isChecking: Bool = false
    @Published var isUpdating: Bool = false
    @Published var isPreDownloading: Bool = false
    @Published var isReadyToRestart: Bool = false
    @Published var downloadProgress: Double = 0
    @Published var updateStageText: String? = nil
    @Published var lastStatusText: String? = nil
    @Published var hasAvailableUpdate: Bool = false
    @Published var availableUpdate: AvailableUpdateInfo? = nil
    @Published var signingStatus: AppSigningPersistenceStatus = .unknown
    @Published var autoCheckEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: Self.autoCheckEnabledKey)
            if autoCheckEnabled {
                ensurePeriodicTimerRunning()
            } else {
                periodicTimer?.invalidate()
                periodicTimer = nil
            }
        }
    }

    private var stagedUpdate: StagedUpdateInfo? = nil
    private var periodicTimer: Timer?
    private var hasScheduledLaunchCheck: Bool = false

    private init() {
        if UserDefaults.standard.object(forKey: Self.autoCheckEnabledKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = UserDefaults.standard.bool(forKey: Self.autoCheckEnabledKey)
        }
        Self.cleanupStaleUpdateDirectories()
        refreshSigningPersistenceStatusAsync()
    }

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

    var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    var skippedVersion: String? {
        UserDefaults.standard.string(forKey: Self.skippedVersionKey)?.nilIfEmpty
    }

    func skipVersion(_ version: String) {
        let normalized = Self.normalizeVersionString(version)
        UserDefaults.standard.set(normalized, forKey: Self.skippedVersionKey)
        clearStagedUpdate(deleteFiles: true)
        hasAvailableUpdate = false
        availableUpdate = nil
        updateStageText = nil
        lastStatusText = "已跳过 v\(normalized)"
    }

    func clearSkippedVersion() {
        UserDefaults.standard.removeObject(forKey: Self.skippedVersionKey)
    }

    func refreshSigningPersistenceStatusAsync() {
        guard isRunningFromAppBundle else {
            signingStatus = .nonBundle
            return
        }
        let bundlePath = Bundle.main.bundleURL.path
        Task.detached(priority: .utility) {
            let info = Self.runTool("/usr/bin/codesign", arguments: ["-dvv", bundlePath])
            let authority = Self.parseSigningAuthority(from: info.stderr + "\n" + info.stdout)
            let resolved: AppSigningPersistenceStatus
            if let authority {
                if Self.isAppleOfficialAuthority(authority) {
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

    // MARK: - 启动清理过期临时暂存目录

    nonisolated static func cleanupStaleUpdateDirectories(
        in directory: URL = FileManager.default.temporaryDirectory
    ) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for entry in entries where entry.lastPathComponent.hasPrefix(tempDirectoryPrefix) {
            try? fm.removeItem(at: entry)
        }
    }

    // MARK: - 纯函数安全校验与业务逻辑（供单元测试全覆盖验证）

    nonisolated static func normalizeVersionString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = SemanticVersion(parsing: trimmed) {
            return parsed.displayString
        }
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// 在解压目录中安全定位 .app 本体：
    /// 1. 优先匹配顶层直接解压出的非软链 `.app`（兼容 `build_app.sh --zip`）；
    /// 2. 兼容 CI `build_dmg.sh` 产出的单层文件夹包裹结构（如 `MacAppCleaner/MacAppCleaner.app`）；
    /// 3. 全程严禁跟随或接受任何符号链接（防软链逃逸伪造）。
    nonisolated static func findStagedAppBundle(in extractDir: URL) -> URL? {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let topEntries = try? fm.contentsOfDirectory(
            at: extractDir,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for entry in topEntries where entry.pathExtension.lowercased() == "app" {
            if let values = try? entry.resourceValues(forKeys: Set(keys)),
               values.isDirectory == true,
               values.isSymbolicLink != true {
                return entry
            }
        }

        for dir in topEntries {
            guard let dirValues = try? dir.resourceValues(forKeys: Set(keys)),
                  dirValues.isDirectory == true,
                  dirValues.isSymbolicLink != true,
                  dir.pathExtension.lowercased() != "app",
                  let nestedEntries = try? fm.contentsOfDirectory(
                      at: dir,
                      includingPropertiesForKeys: keys,
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for entry in nestedEntries where entry.pathExtension.lowercased() == "app" {
                if let values = try? entry.resourceValues(forKeys: Set(keys)),
                   values.isDirectory == true,
                   values.isSymbolicLink != true {
                    return entry
                }
            }
        }

        return nil
    }

    /// 严格校验下载地址必须为 HTTPS 且位于 GitHub 官方资产域白名单内，阻断中间人或非官方跳链
    nonisolated static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        if host == "github.com" || host == "objects.githubusercontent.com" || host == "release-assets.githubusercontent.com" {
            return true
        }
        return host.hasSuffix(".githubusercontent.com")
    }

    nonisolated static func isAppleOfficialAuthority(_ authority: String) -> Bool {
        authority.hasPrefix("Developer ID Application:")
            || authority.hasPrefix("Apple Distribution:")
            || authority.hasPrefix("Apple Development:")
    }

    /// 裁决更新包签名过渡策略：
    /// 1. 若当前应用为官方 Apple / Developer ID 签名，严禁被 Ad-hoc 或其他开发者证书降级覆盖；
    /// 2. 若当前应用为本机自签名证书（如 MacAppCleaner Local），且新包身份不同，指示更新器沿用本机同一证书重签以永久保留 TCC 权限；
    /// 3. 同证书或当前为 Ad-hoc 时直接保留新包签名。
    nonisolated static func validateSigningTransition(
        runningAuthority: String?,
        stagedAuthority: String?
    ) -> SigningTransitionDecision {
        guard let runningAuthority, !runningAuthority.isEmpty else {
            return .keepAsIs
        }
        if runningAuthority == stagedAuthority {
            return .keepAsIs
        }
        if isAppleOfficialAuthority(runningAuthority) {
            let stagedDesc = stagedAuthority ?? "Ad-hoc 临时签名"
            return .reject(reason: "安全拦截：当前应用由「\(runningAuthority)」签名，禁止降级或替换为「\(stagedDesc)」的安装包。")
        }
        return .resignWithLocalAuthority(runningAuthority)
    }

    nonisolated static func evaluateRelease(
        currentVersion: String,
        payload: GitHubReleasePayload,
        fallbackReleasesURL: URL = releasesPageURL
    ) -> UpdateCheckOutcome {
        let candidateReleaseURL = URL(string: payload.htmlURL)
        let releaseURL = (candidateReleaseURL.map { isAllowedDownloadURL($0) } == true ? candidateReleaseURL : nil) ?? fallbackReleasesURL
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

    /// 应用内自更新专用：优先挑选带版本号的扁平自更新包（如 MacAppCleaner-v1.5.1.zip），否则回退任意通过 HTTPS + GitHub 白名单校验的 .zip
    nonisolated static func pickAutoInstallZipURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        let validZips: [(name: String, url: URL)] = assets.compactMap { asset in
            guard asset.name.lowercased().hasSuffix(".zip"),
                  let url = URL(string: asset.browserDownloadURL),
                  isAllowedDownloadURL(url) else {
                return nil
            }
            return (asset.name, url)
        }
        if let versioned = validZips.first(where: { $0.name.lowercased().contains("-v") }) {
            return versioned.url
        }
        return validZips.first?.url
    }

    /// 挑选与所选 .zip 精确对应的 .zip.sha256 校验文件资产（防止多 ZIP 资产时 SHA-256 错配）
    nonisolated static func pickAutoInstallSHA256URL(
        from assets: [GitHubReleaseAsset]?,
        matchingZipURL: URL? = nil
    ) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        let validChecksums: [(name: String, url: URL)] = assets.compactMap { asset in
            guard asset.name.lowercased().hasSuffix(".zip.sha256"),
                  let url = URL(string: asset.browserDownloadURL),
                  isAllowedDownloadURL(url) else {
                return nil
            }
            return (asset.name, url)
        }

        if let zipFileName = matchingZipURL?.lastPathComponent.lowercased(), !zipFileName.isEmpty {
            let expectedName = "\(zipFileName).sha256"
            if let exact = validChecksums.first(where: { $0.name.lowercased() == expectedName }) {
                return exact.url
            }
            return nil
        }
        return validChecksums.first?.url
    }

    /// 解析标准 `shasum -a 256` 格式（`<64-hex>  filename` 或纯 `<64-hex>`）并规范化为小写
    nonisolated static func parseSHA256Checksum(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstToken = trimmed.split(whereSeparator: { $0.isWhitespace }).first else {
            return nil
        }
        let hex = String(firstToken).lowercased()
        guard hex.count == 64 else { return nil }
        let isHex = hex.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9") || (scalar >= "a" && scalar <= "f")
        }
        return isHex ? hex : nil
    }

    /// 使用系统原生 CryptoKit 分块流式计算文件 SHA-256（256 KB 块，低内存占用）
    nonisolated static func computeFileSHA256(at fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func pickPreferredDownloadURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        for asset in assets {
            let lower = asset.name.lowercased()
            if (lower.hasSuffix(".zip") || lower.hasSuffix(".dmg")),
               let url = URL(string: asset.browserDownloadURL),
               isAllowedDownloadURL(url) {
                return url
            }
        }
        return nil
    }

    /// 清洗 GitHub Release Markdown 常见标记（###、**、`、-），让原生弹窗中的更新日志清晰易读
    nonisolated static func summarizeReleaseNotes(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "前往 GitHub Releases 查看完整更新日志。"
        }

        let cleanedLines: [String] = trimmed
            .components(separatedBy: .newlines)
            .map { rawLine in
                var line = rawLine.trimmingCharacters(in: .whitespaces)
                while line.hasPrefix("#") {
                    line.removeFirst()
                }
                line = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    line = "• " + String(line.dropFirst(2))
                }
                line = line.replacingOccurrences(of: "**", with: "")
                line = line.replacingOccurrences(of: "`", with: "")
                return line
            }
            .filter { !$0.isEmpty }

        let joined = cleanedLines.joined(separator: "\n")
        guard !joined.isEmpty else {
            return "前往 GitHub Releases 查看完整更新日志。"
        }
        if joined.count <= 480 {
            return joined
        }
        let endIdx = joined.index(joined.startIndex, offsetBy: 480)
        return String(joined[..<endIdx]) + "…"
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

    /// 生成独立脱离主进程组的原子替换与自动重启脚本（含失败自动回滚；提权模式下通过 launchctl asuser 切回原登录用户会话重启，严禁 root 拉起 GUI）
    nonisolated static func buildDetachedReplaceScript(
        parentPID: Int32,
        stagedAppPath: String,
        targetAppPath: String,
        backupAppPath: String,
        cleanupRootDir: String,
        relaunchAsUserID: uid_t? = nil
    ) -> String {
        func sq(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }

        let relaunchCommand: String
        if let uid = relaunchAsUserID {
            relaunchCommand = "/bin/launchctl asuser \(uid) /usr/bin/open -n \"$TARGET_APP\""
        } else {
            relaunchCommand = "/usr/bin/open -n \"$TARGET_APP\""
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

        # 4. 清理旧备份与临时目录，在原登录用户会话中重新拉起新版本
        /bin/rm -rf "$BACKUP_APP" "$CLEANUP_DIR" 2>/dev/null || true
        \(relaunchCommand)
        """
    }

    // MARK: - 启动 8 秒后静默检查 + 每 2 小时定时巡检 + 后台预下载暂存

    func scheduleAutomaticCheckIfNeeded() {
        guard !hasScheduledLaunchCheck else { return }
        hasScheduledLaunchCheck = true
        guard autoCheckEnabled else { return }

        ensurePeriodicTimerRunning()

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled, let self, self.autoCheckEnabled else { return }
            await self.performCheck(presentAlert: false)
        }
    }

    private func ensurePeriodicTimerRunning() {
        guard periodicTimer == nil else { return }
        let timer = Timer(timeInterval: Self.autoCheckIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.autoCheckEnabled else { return }
                await self.performCheck(presentAlert: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        periodicTimer = timer
    }

    // MARK: - 手动检查更新

    func checkForUpdatesManually(presentAlert: Bool = true) {
        guard !isChecking, !isUpdating else { return }
        Task { [weak self] in
            guard let self else { return }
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
        let (outcome, zipURL, sha256URL) = await Self.fetchLatestRelease(currentVersion: currentVer)
        self.isChecking = false

        switch outcome {
        case .upToDate(let current, _):
            clearStagedUpdate(deleteFiles: true)
            self.hasAvailableUpdate = false
            self.availableUpdate = nil
            if presentAlert {
                self.lastStatusText = "已是最新 v\(current)"
            }
        case .updateAvailable(let current, let latest, let title, let releaseNotes, let releasePageURL, let directDownloadURL):
            let normalizedLatest = Self.normalizeVersionString(latest)
            // 静默巡检时尊重用户「跳过此版本」选择；手动检查仍展示新版本
            if !presentAlert, let skipped = skippedVersion, skipped == normalizedLatest {
                return
            }

            let info = AvailableUpdateInfo(
                currentVersion: current,
                latestVersion: latest,
                title: title,
                releaseNotes: releaseNotes,
                releasePageURL: releasePageURL,
                autoInstallZipURL: zipURL,
                sha256DownloadURL: sha256URL,
                directDownloadURL: directDownloadURL
            )

            // 若已有同版本的预下载暂存包且文件完整存在，直接复用就绪态
            if let existing = stagedUpdate,
               existing.update.latestVersion == info.latestVersion,
               FileManager.default.fileExists(atPath: existing.stagedAppURL.path) {
                self.availableUpdate = info
                self.hasAvailableUpdate = true
                self.isReadyToRestart = true
                self.lastStatusText = "v\(latest) 已就绪，可秒级重启更新"
            } else {
                clearStagedUpdate(deleteFiles: true)
                self.availableUpdate = info
                self.hasAvailableUpdate = true
                self.lastStatusText = "发现新版本 v\(latest)"

                // 静默检查发现新版本且支持自动安装时，在后台默默预下载、SHA-256 校验并暂存
                if !presentAlert, info.autoInstallZipURL != nil, isRunningFromAppBundle {
                    startSilentPreDownloadAndStage(info)
                }
            }
        case .noReleasePublished(let current, _):
            clearStagedUpdate(deleteFiles: true)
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

    private func clearStagedUpdate(deleteFiles: Bool) {
        if deleteFiles, let existing = stagedUpdate {
            try? FileManager.default.removeItem(at: existing.stageRoot)
        }
        stagedUpdate = nil
        isReadyToRestart = false
    }

    // MARK: - 后台静默预下载、SHA-256 校验、解压验签并暂存（零打扰，就绪后秒级重启）

    private func startSilentPreDownloadAndStage(_ update: AvailableUpdateInfo) {
        guard !isPreDownloading, !isUpdating,
              let zipURL = update.autoInstallZipURL,
              Self.isAllowedDownloadURL(zipURL),
              isRunningFromAppBundle else {
            return
        }

        isPreDownloading = true
        let currentAppURL = Bundle.main.bundleURL
        let userAgent = "MacAppCleaner/\(currentVersionString)"

        Task { [weak self] in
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
                let delegate = ZipDownloadDelegate(destinationURL: zipDestination) { _ in }
                _ = try await delegate.download(url: zipURL, userAgent: userAgent)

                try await Self.verifySHA256IfAvailable(
                    zipURL: zipDestination,
                    sha256URL: update.sha256DownloadURL,
                    userAgent: userAgent
                )

                let stagedAppURL = try await Task.detached(priority: .utility) {
                    try Self.extractVerifyAndAlignSignature(
                        zipURL: zipDestination,
                        stageRoot: stageRoot,
                        runningAppURL: currentAppURL
                    )
                }.value

                // 暂存完成后删除原始 .zip 节省磁盘空间，仅保留已验签对齐的 .app
                try? FileManager.default.removeItem(at: zipDestination)

                // 若期间用户跳过了此版本，立即丢弃暂存
                if let skipped = self.skippedVersion, skipped == Self.normalizeVersionString(update.latestVersion) {
                    try? FileManager.default.removeItem(at: stageRoot)
                    self.isPreDownloading = false
                    return
                }

                self.stagedUpdate = StagedUpdateInfo(
                    update: update,
                    stagedAppURL: stagedAppURL,
                    stageRoot: stageRoot
                )
                self.isPreDownloading = false
                self.isReadyToRestart = true
                self.lastStatusText = "v\(update.latestVersion) 已就绪，可秒级重启更新"
            } catch {
                // 静默预下载失败不弹窗打扰用户，保留普通“下载并重启更新”入口并清理临时目录
                try? FileManager.default.removeItem(at: stageRoot)
                self.isPreDownloading = false
            }
        }
    }

    // MARK: - 秒级应用已暂存更新 / 或立即前台下载并重启更新

    func applyStagedUpdateOrDownload(_ update: AvailableUpdateInfo) {
        guard !isUpdating else { return }

        // 防止中断正在执行的磁盘清理或卸载操作
        if AppViewModel.shared?.isExecutingCleanup == true {
            presentBusyCleanupGuardAlert()
            return
        }

        // 快速路径：后台已预下载并暂存同版本，先做替换前二次验签（封堵本地暂存目录篡改窗口），随后 < 1s 秒级重启
        if let staged = stagedUpdate,
           staged.update.latestVersion == update.latestVersion,
           FileManager.default.fileExists(atPath: staged.stagedAppURL.path),
           isRunningFromAppBundle {
            isUpdating = true
            downloadProgress = 1.0
            updateStageText = "正在复核安装包签名并重启…"
            lastStatusText = "即将重启更新…"

            let currentAppURL = Bundle.main.bundleURL
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try Self.reverifyStagedAppBeforeSwap(
                            stagedAppURL: staged.stagedAppURL,
                            runningAppURL: currentAppURL
                        )
                    }.value

                    try Self.launchDetachedSwapAndTerminate(
                        stagedAppURL: staged.stagedAppURL,
                        targetAppURL: currentAppURL,
                        cleanupRootDir: staged.stageRoot
                    )
                } catch {
                    self.clearStagedUpdate(deleteFiles: true)
                    self.isUpdating = false
                    self.downloadProgress = 0
                    self.updateStageText = nil
                    self.lastStatusText = "暂存校验失败，点击重新下载"
                    self.presentInstallErrorAlert(error: error, fallbackURL: update.releasePageURL)
                }
            }
            return
        }

        // 标准路径：尚未预下载，执行前台高速下载 + SHA-256 + 验签对齐 + 重启更新
        downloadAndInstallUpdate(update)
    }

    func downloadAndInstallUpdate(_ update: AvailableUpdateInfo) {
        guard !isUpdating else { return }

        if AppViewModel.shared?.isExecutingCleanup == true {
            presentBusyCleanupGuardAlert()
            return
        }

        guard let zipURL = update.autoInstallZipURL,
              Self.isAllowedDownloadURL(zipURL),
              isRunningFromAppBundle else {
            NSWorkspace.shared.open(update.directDownloadURL ?? update.releasePageURL)
            return
        }

        clearStagedUpdate(deleteFiles: true)
        isUpdating = true
        downloadProgress = 0
        updateStageText = "正在下载 v\(update.latestVersion)…"
        lastStatusText = "正在下载更新 0%"

        let currentAppURL = Bundle.main.bundleURL
        let userAgent = "MacAppCleaner/\(currentVersionString)"

        Task { [weak self] in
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

                if update.sha256DownloadURL != nil {
                    self.updateStageText = "正在校验 SHA-256 完整性…"
                    self.lastStatusText = "正在校验完整性…"
                }
                try await Self.verifySHA256IfAvailable(
                    zipURL: zipDestination,
                    sha256URL: update.sha256DownloadURL,
                    userAgent: userAgent
                )

                self.updateStageText = "正在解压并校验代码签名…"
                self.lastStatusText = "正在校验安装包…"

                let stagedAppURL = try await Task.detached(priority: .userInitiated) {
                    try Self.extractVerifyAndAlignSignature(
                        zipURL: zipDestination,
                        stageRoot: stageRoot,
                        runningAppURL: currentAppURL
                    )
                }.value

                try? FileManager.default.removeItem(at: zipDestination)

                self.updateStageText = "校验通过，正在重启并应用更新…"
                self.lastStatusText = "即将重启更新…"

                try Self.launchDetachedSwapAndTerminate(
                    stagedAppURL: stagedAppURL,
                    targetAppURL: currentAppURL,
                    cleanupRootDir: stageRoot
                )
            } catch {
                // 任何一步失败立即清理临时暂存目录，不留孤儿文件
                try? FileManager.default.removeItem(at: stageRoot)
                self.isUpdating = false
                self.downloadProgress = 0
                self.updateStageText = nil
                self.lastStatusText = "自动更新失败，点击重试"
                self.presentInstallErrorAlert(error: error, fallbackURL: update.releasePageURL)
            }
        }
    }

    /// 当 Release 附带 `.zip.sha256` 资产时，强制下载并执行 CryptoKit SHA-256 完整性比对（Fail-Closed）
    private nonisolated static func verifySHA256IfAvailable(
        zipURL: URL,
        sha256URL: URL?,
        userAgent: String
    ) async throws {
        guard let sha256URL else { return }
        guard isAllowedDownloadURL(sha256URL) else {
            throw UpdateInstallError.checksumMismatch("校验文件下载地址不在官方白名单内，已拦截安装")
        }

        var request = URLRequest(url: sha256URL)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw UpdateInstallError.checksumMismatch("下载 SHA-256 校验文件失败（HTTP \(status)），已中止安装")
        }
        guard let text = String(data: data, encoding: .utf8),
              let expectedHash = parseSHA256Checksum(from: text) else {
            throw UpdateInstallError.checksumMismatch("SHA-256 校验文件格式异常，已中止安装")
        }

        let actualHash = try await Task.detached(priority: .userInitiated) {
            try computeFileSHA256(at: zipURL)
        }.value

        guard actualHash == expectedHash else {
            throw UpdateInstallError.checksumMismatch("安装包 SHA-256 完整性校验不匹配，可能已损坏或被篡改，已中止安装")
        }
    }

    /// 替换前二次验签：封堵后台预下载完成后、用户点击重启前的本地暂存目录篡改窗口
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

        let runningInfo = runTool("/usr/bin/codesign", arguments: ["-dvv", runningAppURL.path])
        let stagedInfo = runTool("/usr/bin/codesign", arguments: ["-dvv", stagedAppURL.path])
        let runningAuthority = parseSigningAuthority(from: runningInfo.stderr + "\n" + runningInfo.stdout)
        let stagedAuthority = parseSigningAuthority(from: stagedInfo.stderr + "\n" + stagedInfo.stdout)

        if case .reject(let reason) = validateSigningTransition(
            runningAuthority: runningAuthority,
            stagedAuthority: stagedAuthority
        ) {
            throw UpdateInstallError.signatureMismatch(reason)
        }

        let verify = runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", stagedAppURL.path])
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

        // 1. 使用系统 ditto 解压（完整保留符号链接、可执行权限与代码签名）
        let unzipResult = runTool("/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extractDir.path])
        guard unzipResult.exitCode == 0 else {
            throw UpdateInstallError.extractionFailed(unzipResult.stderr.nilIfEmpty ?? "ditto 解压失败")
        }

        // 2. 定位解压出的 .app 目录（兼容直接 .app 或 MacAppCleaner/MacAppCleaner.app 嵌套，严禁软链接伪造）
        guard let stagedApp = findStagedAppBundle(in: extractDir) else {
            throw UpdateInstallError.invalidBundle("更新包中未找到有效的 .app 应用本体")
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

        // 5. 安全防降级 + TCC 免重授签名身份对齐
        let runningInfo = runTool("/usr/bin/codesign", arguments: ["-dvv", runningAppURL.path])
        let stagedInfo = runTool("/usr/bin/codesign", arguments: ["-dvv", stagedApp.path])
        let runningAuthority = parseSigningAuthority(from: runningInfo.stderr + "\n" + runningInfo.stdout)
        let stagedAuthority = parseSigningAuthority(from: stagedInfo.stderr + "\n" + stagedInfo.stdout)

        switch validateSigningTransition(runningAuthority: runningAuthority, stagedAuthority: stagedAuthority) {
        case .keepAsIs:
            break
        case .reject(let reason):
            throw UpdateInstallError.signatureMismatch(reason)
        case .resignWithLocalAuthority(let localAuthority):
            let identities = runTool("/usr/bin/security", arguments: ["find-identity", "-v", "-p", "codesigning"])
            if identities.stdout.contains("\"\(localAuthority)\"") {
                let resign = runTool("/usr/bin/codesign", arguments: [
                    "--force", "--deep", "--timestamp=none", "--sign", localAuthority, stagedApp.path
                ])
                if resign.exitCode != 0 {
                    throw UpdateInstallError.signatureMismatch("使用本机证书「\(localAuthority)」对齐签名失败：\(resign.stderr)")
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
        let isParentWritable = FileManager.default.isWritableFile(atPath: parentDir.path)

        let scriptBody = buildDetachedReplaceScript(
            parentPID: getpid(),
            stagedAppPath: stagedAppURL.path,
            targetAppPath: targetAppURL.path,
            backupAppPath: backupURL.path,
            cleanupRootDir: cleanupRootDir.path,
            relaunchAsUserID: isParentWritable ? nil : getuid()
        )

        let scriptURL = cleanupRootDir.appendingPathComponent("apply_update.sh")
        try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
        chmod(scriptURL.path, 0o700)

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
            // 当 /Applications 归属 root 不可直接写入时，通过安全提权通道后台执行替换，
            // 并由脚本末尾的 `launchctl asuser <uid>` 切回当前登录用户会话拉起新版 GUI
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

    private nonisolated static func fetchLatestRelease(currentVersion: String) async -> (UpdateCheckOutcome, URL?, URL?) {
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
                    nil,
                    nil
                )
            }

            if http.statusCode == 404 {
                return (.noReleasePublished(current: currentVersion, releasesPageURL: releasesPageURL), nil, nil)
            }
            if http.statusCode == 403 {
                return (
                    .failed(
                        current: currentVersion,
                        message: "GitHub API 暂时限流，你可以直接打开发布页查看最新版本。",
                        releasesPageURL: releasesPageURL
                    ),
                    nil,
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
                    nil,
                    nil
                )
            }

            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            let outcome = evaluateRelease(currentVersion: currentVersion, payload: payload)
            let zipURL = pickAutoInstallZipURL(from: payload.assets)
            let sha256URL = pickAutoInstallSHA256URL(from: payload.assets, matchingZipURL: zipURL)
            return (outcome, zipURL, sha256URL)
        } catch {
            return (
                .failed(
                    current: currentVersion,
                    message: "无法连接 GitHub 检查更新（\(error.localizedDescription)）。",
                    releasesPageURL: releasesPageURL
                ),
                nil,
                nil
            )
        }
    }

    private func presentUpdateDialog(_ update: AvailableUpdateInfo) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational

        let canAutoInstall = (update.autoInstallZipURL != nil && isRunningFromAppBundle)
        let isStagedReady = canAutoInstall
            && isReadyToRestart
            && stagedUpdate?.update.latestVersion == update.latestVersion

        alert.messageText = isStagedReady
            ? "新版本 \(update.title) 已就绪"
            : "发现新版本 \(update.title)"

        let hint: String
        if isStagedReady {
            hint = "新版本已在后台完成下载、SHA-256 与代码签名校验，点击「立即重启更新」即可在 1 秒内完成升级并重启。"
        } else if canAutoInstall {
            hint = "点击「下载并重启更新」后将自动下载、校验完整性与签名、替换应用并重新启动，无需手动拖拽安装。"
        } else {
            hint = "点击前往 GitHub Releases 下载最新安装包。"
        }

        alert.informativeText = "当前版本：v\(update.currentVersion)  →  最新版本：v\(update.latestVersion)\n\(hint)\n\n\(update.releaseNotes)"

        if canAutoInstall {
            alert.addButton(withTitle: isStagedReady ? "立即重启更新" : "下载并重启更新")
            alert.addButton(withTitle: "稍后")
            alert.addButton(withTitle: "跳过此版本")
        } else {
            alert.addButton(withTitle: "前往下载")
            alert.addButton(withTitle: "稍后")
            alert.addButton(withTitle: "跳过此版本")
        }

        let response = alert.runModal()
        if canAutoInstall {
            if response == .alertFirstButtonReturn {
                applyStagedUpdateOrDownload(update)
            } else if response == .alertThirdButtonReturn {
                skipVersion(update.latestVersion)
            }
        } else {
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(update.directDownloadURL ?? update.releasePageURL)
            } else if response == .alertThirdButtonReturn {
                skipVersion(update.latestVersion)
            }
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

    private func presentBusyCleanupGuardAlert() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "当前正在执行清理任务"
        alert.informativeText = "为避免中断正在进行的文件移入废纸篓操作，请等待当前清理完成后再点击「重启更新」。"
        alert.addButton(withTitle: "好")
        alert.runModal()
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

    /// 并发双管道排空读取，彻底杜绝子进程输出超过 64KB 导致的管道缓冲区死锁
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
            let group = DispatchGroup()
            var outData = Data()
            var errData = Data()

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }

            proc.waitUntilExit()
            group.wait()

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
    case downloadHTTPStatus(Int)
    case checksumMismatch(String)
    case extractionFailed(String)
    case invalidBundle(String)
    case signatureMismatch(String)
    case permissionDenied(String)

    var errorDescription: String? {
        switch self {
        case .downloadHTTPStatus(let code): return "下载更新包失败（服务器返回 HTTP \(code)）"
        case .checksumMismatch(let msg): return msg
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
