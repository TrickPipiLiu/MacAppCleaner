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

/// 手动触发的 GitHub Releases 版本检查服务（零后台静默联网、零第三方依赖）
@MainActor
final class AppUpdateChecker: ObservableObject {
    static let shared = AppUpdateChecker()

    nonisolated static let releasesPageURL = URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases")!
    nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/TrickPipiLiu/MacAppCleaner/releases/latest")!

    @Published var isChecking: Bool = false
    @Published var lastStatusText: String? = nil
    @Published var hasAvailableUpdate: Bool = false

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

    /// 纯函数比对逻辑（供单元测试直接验证版本判定与下载资产挑选）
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

    nonisolated static func pickPreferredDownloadURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        let preferred = assets.first {
            let lower = $0.name.lowercased()
            return lower.hasSuffix(".dmg") || lower.hasSuffix(".zip")
        }
        guard let rawURL = preferred?.browserDownloadURL else { return nil }
        return URL(string: rawURL)
    }

    nonisolated static func summarizeReleaseNotes(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "前往 GitHub Releases 查看完整更新日志并下载安装包。"
        }
        if trimmed.count <= 480 {
            return trimmed
        }
        let endIdx = trimmed.index(trimmed.startIndex, offsetBy: 480)
        return String(trimmed[..<endIdx]) + "…"
    }

    func checkForUpdatesManually(presentAlert: Bool = true) {
        guard !isChecking else { return }
        isChecking = true
        lastStatusText = "正在检查更新…"

        let currentVer = currentVersionString
        Task {
            let outcome = await Self.fetchLatestReleaseOutcome(currentVersion: currentVer)
            self.isChecking = false

            switch outcome {
            case .upToDate(let current, _):
                self.hasAvailableUpdate = false
                self.lastStatusText = "已是最新 v\(current)"
            case .updateAvailable(_, let latest, _, _, _, _):
                self.hasAvailableUpdate = true
                self.lastStatusText = "发现新版本 v\(latest)"
            case .noReleasePublished(let current, _):
                self.hasAvailableUpdate = false
                self.lastStatusText = "当前 v\(current)（暂无公开 Release）"
            case .failed(_, _, _):
                self.hasAvailableUpdate = false
                self.lastStatusText = "检查失败，点击重试"
            }

            if presentAlert {
                self.presentOutcomeAlert(outcome)
            }
        }
    }

    private nonisolated static func fetchLatestReleaseOutcome(currentVersion: String) async -> UpdateCheckOutcome {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacAppCleaner/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(
                    current: currentVersion,
                    message: "未收到有效的网络响应，请稍后重试。",
                    releasesPageURL: releasesPageURL
                )
            }

            if http.statusCode == 404 {
                return .noReleasePublished(current: currentVersion, releasesPageURL: releasesPageURL)
            }
            if http.statusCode == 403 {
                return .failed(
                    current: currentVersion,
                    message: "GitHub API 暂时限流，你可以直接打开发布页查看最新版本。",
                    releasesPageURL: releasesPageURL
                )
            }
            guard (200...299).contains(http.statusCode) else {
                return .failed(
                    current: currentVersion,
                    message: "更新服务器返回状态码 \(http.statusCode)，请稍后重试。",
                    releasesPageURL: releasesPageURL
                )
            }

            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            return evaluateRelease(currentVersion: currentVersion, payload: payload)
        } catch {
            return .failed(
                current: currentVersion,
                message: "无法连接 GitHub 检查更新（\(error.localizedDescription)）。",
                releasesPageURL: releasesPageURL
            )
        }
    }

    private func presentOutcomeAlert(_ outcome: UpdateCheckOutcome) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()

        switch outcome {
        case .upToDate(let current, let latest):
            alert.alertStyle = .informational
            alert.messageText = "当前已是最新版本"
            alert.informativeText = "MacAppCleaner v\(current) 已是最新可用版本（远程最新：v\(latest)）。"
            alert.addButton(withTitle: "好")
            alert.runModal()

        case .updateAvailable(let current, let latest, let title, let releaseNotes, let releasePageURL, let directDownloadURL):
            alert.alertStyle = .informational
            alert.messageText = "发现新版本 \(title)"
            alert.informativeText = "当前版本：v\(current)  →  最新版本：v\(latest)\n\n\(releaseNotes)"
            alert.addButton(withTitle: directDownloadURL != nil ? "立即下载安装包" : "前往发布页下载")
            if directDownloadURL != nil {
                alert.addButton(withTitle: "查看发布说明")
            }
            alert.addButton(withTitle: "稍后")

            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                NSWorkspace.shared.open(directDownloadURL ?? releasePageURL)
            } else if directDownloadURL != nil && response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(releasePageURL)
            }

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
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
