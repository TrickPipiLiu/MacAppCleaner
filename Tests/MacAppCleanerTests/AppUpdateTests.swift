import Foundation
import Testing
@testable import MacAppCleaner

@Suite("自动更新引擎安全加固与状态机回归")
struct AppUpdateHardeningTests {

    @Test("Fail-Closed URL 白名单精确放行仓库 releases 与官方资产域，拦截通配与路径穿越")
    func trustedGitHubReleaseURLAllowlist() {
        #expect(AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/MacAppCleaner-v1.5.1.zip")!))
        #expect(AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://github.com/trickpipiliu/macappcleaner/releases/tag/v1.5.1")!))
        #expect(AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases")!))
        #expect(AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/123/app.zip")!))
        #expect(AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/123/app.zip")!))

        // 严禁通配 .githubusercontent.com
        #expect(!AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://raw.githubusercontent.com/TrickPipiLiu/MacAppCleaner/main/app.zip")!))
        #expect(!AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://user-images.githubusercontent.com/123/app.zip")!))
        // 严禁其他 GitHub 仓库或非 releases 路径
        #expect(!AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://github.com/OtherOwner/OtherRepo/releases/download/v1.0.0/app.zip")!))
        #expect(!AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/archive/refs/heads/main.zip")!))
        // 严禁路径穿越与非 HTTPS
        #expect(!AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/../../other.zip")!))
        #expect(!AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/%2e%2e/other.zip")!))
        #expect(!AppUpdateChecker.isTrustedGitHubReleaseURL(URL(string: "http://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.5.1/app.zip")!))
    }

    @Test("双轨签名校验：TeamIdentifier 强制一致与本地自签证书免重授对齐")
    func dualTrackSigningValidation() {
        let devIDOutput = """
        Identifier=com.trickpipiliu.MacAppCleaner
        Authority=Developer ID Application: Demo Dev (ABCDE12345)
        TeamIdentifier=ABCDE12345
        """
        #expect(AppUpdateChecker.parseTeamIdentifier(from: devIDOutput) == "ABCDE12345")

        let localOutput = """
        Identifier=com.trickpipiliu.MacAppCleaner
        Authority=MacAppCleaner Local
        TeamIdentifier=not set
        """
        #expect(AppUpdateChecker.parseTeamIdentifier(from: localOutput) == nil)

        // 官方证书 TeamIdentifier 不一致或降级为 Ad-hoc 必须拒绝
        if case .reject = AppUpdateChecker.validateSigningTransition(
            running: SigningIdentityInfo(authority: "Developer ID Application: Demo Dev (ABCDE12345)", teamIdentifier: "ABCDE12345"),
            staged: SigningIdentityInfo(authority: "Developer ID Application: Other (ZZZZZ99999)", teamIdentifier: "ZZZZZ99999")
        ) {
            // expected
        } else {
            Issue.record("预期拦截 TeamIdentifier 不一致的更新包")
        }

        // 官方证书续期换名但 TeamIdentifier 相同应放行
        #expect(
            AppUpdateChecker.validateSigningTransition(
                running: SigningIdentityInfo(authority: "Developer ID Application: Old (ABCDE12345)", teamIdentifier: "ABCDE12345"),
                staged: SigningIdentityInfo(authority: "Developer ID Application: New (ABCDE12345)", teamIdentifier: "ABCDE12345")
            ) == .keepAsIs
        )

        // 本机自签证书应走同证书重签对齐以保留 TCC 权限
        #expect(
            AppUpdateChecker.validateSigningTransition(
                running: SigningIdentityInfo(authority: "MacAppCleaner Local", teamIdentifier: nil),
                staged: SigningIdentityInfo(authority: nil, teamIdentifier: nil)
            ) == .resignWithLocalAuthority("MacAppCleaner Local")
        )
    }

    @Test("原地替换能力检测拦截 /Volumes/ 只读卷与非 .app 路径，且缺失 SHA-256 时禁止自更新")
    func selfReplaceCapabilityAndMandatorySHA256() {
        if case .unsupported = AppUpdateSecurity.evaluateSelfReplaceCapability(bundleURL: URL(fileURLWithPath: "/Volumes/MacAppCleaner/MacAppCleaner.app")) {
            // expected
        } else {
            Issue.record("预期拦截 /Volumes/ 只读 DMG 挂载卷中的原地替换")
        }

        if case .unsupported = AppUpdateSecurity.evaluateSelfReplaceCapability(bundleURL: URL(fileURLWithPath: "/usr/local/bin/MacAppCleaner")) {
            // expected
        } else {
            Issue.record("预期拦截非 .app 路径的原地替换")
        }

        let missingShaRelease = AppReleaseInfo(
            tagName: "v1.6.0",
            version: "1.6.0",
            currentVersion: "1.5.1",
            title: "MacAppCleaner v1.6.0",
            htmlURL: AppUpdateChecker.releasesPageURL,
            zipDownloadURL: URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases/download/v1.6.0/MacAppCleaner-v1.6.0.zip")!,
            sha256DownloadURL: nil,
            directDownloadURL: nil,
            releaseNotes: ""
        )
        #expect(!missingShaRelease.hasCompleteTrustedAutoInstallAssets)
    }

    @Test("SecureFileWriter 以 0o700 原子写入脚本且 2 小时冷却判定准确")
    func secureFileWriterAndCheckCooldown() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacAppCleaner-Test-SecureWriter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptURL = tempDir.appendingPathComponent("apply_update.sh")
        let scriptContent = AppUpdateChecker.buildPositionalReplaceScript()
        try SecureFileWriter.writeAtomically(Data(scriptContent.utf8), to: scriptURL, permissions: 0o700)

        let attrs = try FileManager.default.attributesOfItem(atPath: scriptURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o700)
        #expect(try String(contentsOf: scriptURL, encoding: .utf8) == scriptContent)
        #expect(scriptContent.contains("OLD_PID=\"$1\""))
        #expect(scriptContent.contains("/usr/bin/xattr -dr com.apple.quarantine \"$TARGET_APP\""))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(AppUpdateChecker.isCheckDue(lastCheckTimestamp: 0, now: now))
        #expect(!AppUpdateChecker.isCheckDue(lastCheckTimestamp: now.timeIntervalSince1970 - 3600, now: now))
        #expect(AppUpdateChecker.isCheckDue(lastCheckTimestamp: now.timeIntervalSince1970 - 7200, now: now))
    }
}
