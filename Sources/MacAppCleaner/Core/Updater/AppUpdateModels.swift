import Foundation

/// 轻量语义化版本解析与比对（支持 v1.5.1 / 1.5 / 1.5.1-beta.1 等常见 GitHub Tag 格式）
struct SemanticVersion: Comparable, Equatable, Sendable {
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

struct GitHubReleaseAsset: Decodable, Equatable, Sendable {
    let name: String
    let browserDownloadURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

struct GitHubReleasePayload: Decodable, Equatable, Sendable {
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

/// 标准化发布版本信息（Fail-Closed：应用内自动安装必须同时具备受信任的 .zip 与 .zip.sha256）
struct AppReleaseInfo: Equatable, Sendable {
    let tagName: String
    let version: String
    let currentVersion: String
    let title: String
    let htmlURL: URL
    let zipDownloadURL: URL?
    let sha256DownloadURL: URL?
    let directDownloadURL: URL?
    let releaseNotes: String

    /// 兼容旧视图字段名
    var latestVersion: String { version }
    var releasePageURL: URL { htmlURL }
    var autoInstallZipURL: URL? { zipDownloadURL }

    /// Fail-Closed：必须同时拥有受信任的 .zip 和对应的 .zip.sha256 资产才允许应用内自动安装
    var hasCompleteTrustedAutoInstallAssets: Bool {
        zipDownloadURL != nil && sha256DownloadURL != nil
    }
}

typealias AvailableUpdateInfo = AppReleaseInfo

/// 统一应用内更新状态机（单一真源，消除多布尔值竞态）
enum AppUpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(version: String)
    case available(AppReleaseInfo)
    case downloading(release: AppReleaseInfo, progress: Double, silent: Bool)
    case verifying(release: AppReleaseInfo, stage: String, silent: Bool)
    case readyToRestart(AppReleaseInfo)
    case installing(version: String)
    case failed(message: String, release: AppReleaseInfo?)

    var activeRelease: AppReleaseInfo? {
        switch self {
        case .available(let r),
             .downloading(let r, _, _),
             .verifying(let r, _, _),
             .readyToRestart(let r):
            return r
        case .failed(_, let r):
            return r
        case .idle, .checking, .upToDate, .installing:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        case .idle, .upToDate, .available, .readyToRestart, .failed:
            return false
        }
    }

    var isForegroundBusy: Bool {
        switch self {
        case .checking, .installing:
            return true
        case .downloading(_, _, let silent), .verifying(_, _, let silent):
            return !silent
        case .idle, .upToDate, .available, .readyToRestart, .failed:
            return false
        }
    }
}

struct StagedUpdateInfo: Equatable, Sendable {
    let release: AppReleaseInfo
    let stagedAppURL: URL
    let stageRoot: URL
}

enum UpdateCheckOutcome: Equatable, Sendable {
    case upToDate(current: String, latest: String)
    case updateAvailable(
        current: String,
        latest: String,
        tagName: String,
        title: String,
        releaseNotes: String,
        releasePageURL: URL,
        directDownloadURL: URL?
    )
    case noReleasePublished(current: String, releasesPageURL: URL)
    case failed(current: String, message: String, releasesPageURL: URL)
}

/// 当前运行环境的原地替换能力分级
enum SelfReplaceCapability: Equatable, Sendable {
    /// 位于可写目录的标准 .app（如 ~/Applications 或当前用户可写的 /Applications）
    case directWritable
    /// 位于不可直接写入的标准 .app（如 root 属主 /Applications，可通过 AdminScriptRunner 提权替换并在用户态重启）
    case requiresAdminEscalation
    /// 禁止原地替换（非 .app 调试运行，或位于 /Volumes/ 只读 DMG 挂载卷）
    case unsupported(reason: String)

    var canSelfReplace: Bool {
        switch self {
        case .directWritable, .requiresAdminEscalation:
            return true
        case .unsupported:
            return false
        }
    }

    var canDirectReplaceWithoutAdmin: Bool {
        if case .directWritable = self { return true }
        return false
    }
}

/// 代码签名身份信息（同时提取 Authority 与 TeamIdentifier）
struct SigningIdentityInfo: Equatable, Sendable {
    let authority: String?
    let teamIdentifier: String?
}

/// 签名迁移安全裁决（严禁高信任官方证书向 Ad-hoc 或陌生证书/陌生 Team ID 降级）
enum SigningTransitionDecision: Equatable, Sendable {
    case keepAsIs
    case resignWithLocalAuthority(String)
    case reject(reason: String)
}

/// 当前应用代码签名持久度（用于向用户直观展示“更新是否免重授隐私权限”）
enum AppSigningPersistenceStatus: Equatable, Sendable {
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

enum UpdateInstallError: LocalizedError, Sendable {
    case missingTrustedAssets(String)
    case unsupportedBundleLocation(String)
    case downloadHTTPStatus(Int)
    case checksumMismatch(String)
    case extractionFailed(String)
    case invalidBundle(String)
    case signatureMismatch(String)
    case scriptWriteFailed(String)
    case permissionDenied(String)

    var errorDescription: String? {
        switch self {
        case .missingTrustedAssets(let msg): return msg
        case .unsupportedBundleLocation(let msg): return msg
        case .downloadHTTPStatus(let code): return "下载更新包失败（服务器返回 HTTP \(code)）"
        case .checksumMismatch(let msg): return msg
        case .extractionFailed(let msg): return "解压更新包失败：\(msg)"
        case .invalidBundle(let msg): return msg
        case .signatureMismatch(let msg): return msg
        case .scriptWriteFailed(let msg): return msg
        case .permissionDenied(let msg): return msg
        }
    }
}
