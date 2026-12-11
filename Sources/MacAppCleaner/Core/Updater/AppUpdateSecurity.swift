import Foundation
import CryptoKit
import Darwin

/// 安全原子文件写入器：先以目标 POSIX 权限（如 0o700）创建独立临时文件，fsync 后通过 replaceItemAt 原子落盘，消除 umask 权限窗口
enum SecureFileWriter {
    nonisolated static func writeAtomically(
        _ data: Data,
        to destinationURL: URL,
        permissions: mode_t = 0o700
    ) throws {
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        let tempURL = parentDir.appendingPathComponent(".\(destinationURL.lastPathComponent).tmp-\(UUID().uuidString)")

        let fd = Darwin.open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, permissions)
        guard fd >= 0 else {
            throw UpdateInstallError.scriptWriteFailed("创建安全临时文件失败（errno=\(errno)）")
        }

        var closed = false
        func cleanupTemp() {
            if !closed {
                _ = Darwin.close(fd)
                closed = true
            }
            try? fm.removeItem(at: tempURL)
        }

        // 显式 fchmod 兜底，避免进程 umask 抹掉目标权限位
        if Darwin.fchmod(fd, permissions) != 0 {
            let err = errno
            cleanupTemp()
            throw UpdateInstallError.scriptWriteFailed("设置临时文件权限失败（errno=\(err)）")
        }

        do {
            try data.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress else { return }
                var totalWritten = 0
                while totalWritten < rawBuffer.count {
                    let written = Darwin.write(
                        fd,
                        baseAddress.advanced(by: totalWritten),
                        rawBuffer.count - totalWritten
                    )
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw UpdateInstallError.scriptWriteFailed("写入临时文件失败（errno=\(errno)）")
                    }
                    totalWritten += written
                }
            }
        } catch {
            cleanupTemp()
            throw error
        }

        _ = Darwin.fsync(fd)
        _ = Darwin.close(fd)
        closed = true

        do {
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destinationURL)
            }
        } catch {
            try? fm.removeItem(at: tempURL)
            throw UpdateInstallError.scriptWriteFailed("原子替换写入文件失败：\(error.localizedDescription)")
        }
    }
}

/// Swift 6 严格并发安全的可变 Data 盒子，用于子进程双管道排空读取
private final class LockedDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func set(_ data: Data) {
        lock.lock()
        storage = data
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

/// 自动更新安全策略、完整性校验、双轨验签与原子替换脚本生成引擎（全部纯函数 / nonisolated，便于单元测试覆盖）
enum AppUpdateSecurity {
    nonisolated static let expectedBundleIdentifier = "com.trickpipiliu.MacAppCleaner"
    nonisolated static let githubOwner = "TrickPipiLiu"
    nonisolated static let githubRepo = "MacAppCleaner"
    nonisolated static let releasesPageURL = URL(string: "https://github.com/TrickPipiLiu/MacAppCleaner/releases")!
    nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/TrickPipiLiu/MacAppCleaner/releases/latest")!
    nonisolated static let tempDirectoryPrefix = "MacAppCleaner-Update-"

    private nonisolated static let trustedGitHubReleasesPathPrefix = "/\(githubOwner.lowercased())/\(githubRepo.lowercased())/releases"
    private nonisolated static let trustedAssetHosts: Set<String> = [
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]

    // MARK: - Fail-Closed URL 白名单

    /// Fail-Closed URL 白名单：
    /// 1. 仅允许 https；
    /// 2. 禁止路径包含 `..`（同时检查原始字符串路径与 URL.pathComponents）；
    /// 3. `github.com` 仅放行 `/TrickPipiLiu/MacAppCleaner/releases` 及其子路径（大小写不敏感）；
    /// 4. 资产直链仅精确放行 `objects.githubusercontent.com` 与 `release-assets.githubusercontent.com`（严禁通配 `.githubusercontent.com`）。
    nonisolated static func isTrustedGitHubReleaseURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }

        // 检查原始路径和规范化组件，彻底阻断 `..` 路径穿越与编码绕过
        if url.pathComponents.contains("..") {
            return false
        }
        let rawStringLower = url.absoluteString.lowercased()
        let pathPortion = rawStringLower.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawStringLower
        if pathPortion.contains("/../") || pathPortion.hasSuffix("/..") || pathPortion.contains("%2e%2e") {
            return false
        }

        if host == "github.com" {
            let normalizedPath = url.path.lowercased()
            return normalizedPath == trustedGitHubReleasesPathPrefix
                || normalizedPath.hasPrefix(trustedGitHubReleasesPathPrefix + "/")
        }

        return trustedAssetHosts.contains(host)
    }

    // MARK: - 原地替换能力检测

    nonisolated static func evaluateSelfReplaceCapability(
        bundleURL: URL,
        fileManager: FileManager = .default
    ) -> SelfReplaceCapability {
        guard bundleURL.pathExtension.lowercased() == "app" else {
            return .unsupported(reason: "当前以非 .app 安装包方式运行，请前往 GitHub Releases 手动下载更新。")
        }

        let standardizedPath = bundleURL.standardizedFileURL.path
        if standardizedPath.hasPrefix("/Volumes/") {
            return .unsupported(reason: "当前正从只读磁盘映像（/Volumes）运行，请先将 MacAppCleaner.app 拖入「应用程序」文件夹后再使用应用内自动更新。")
        }

        let parentDir = bundleURL.deletingLastPathComponent()
        if fileManager.isWritableFile(atPath: parentDir.path) {
            return .directWritable
        }
        return .requiresAdminEscalation
    }

    // MARK: - 临时目录清理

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

    // MARK: - 版本号与 Release 资产挑选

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

    nonisolated static func evaluateRelease(
        currentVersion: String,
        payload: GitHubReleasePayload,
        fallbackReleasesURL: URL = releasesPageURL
    ) -> UpdateCheckOutcome {
        let candidateReleaseURL = URL(string: payload.htmlURL)
        let releaseURL = (candidateReleaseURL.map { isTrustedGitHubReleaseURL($0) } == true ? candidateReleaseURL : nil) ?? fallbackReleasesURL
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
                tagName: cleanLatest,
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
                tagName: cleanLatest,
                title: payload.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "MacAppCleaner v\(remoteSemVer.displayString)",
                releaseNotes: summarizeReleaseNotes(payload.body),
                releasePageURL: releaseURL,
                directDownloadURL: pickPreferredDownloadURL(from: payload.assets)
            )
        } else {
            return .upToDate(current: localSemVer.displayString, latest: remoteSemVer.displayString)
        }
    }

    /// 应用内自更新专用：优先挑选带版本号的扁平自更新包（如 MacAppCleaner-v1.5.1.zip），否则回退任意通过 Fail-Closed 白名单校验的 .zip
    nonisolated static func pickAutoInstallZipURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        let validZips: [(name: String, url: URL)] = assets.compactMap { asset in
            guard asset.name.lowercased().hasSuffix(".zip"),
                  let url = URL(string: asset.browserDownloadURL),
                  isTrustedGitHubReleaseURL(url) else {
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
                  isTrustedGitHubReleaseURL(url) else {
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

    nonisolated static func pickPreferredDownloadURL(from assets: [GitHubReleaseAsset]?) -> URL? {
        guard let assets, !assets.isEmpty else { return nil }
        for asset in assets {
            let lower = asset.name.lowercased()
            if (lower.hasSuffix(".zip") || lower.hasSuffix(".dmg")),
               let url = URL(string: asset.browserDownloadURL),
               isTrustedGitHubReleaseURL(url) {
                return url
            }
        }
        return nil
    }

    // MARK: - SHA-256 校验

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

    // MARK: - 解压目录安全定位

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

    // MARK: - 代码签名与 TeamIdentifier 双轨裁决

    /// 从 `codesign -dv --verbose=2` 输出中提取首个证书签发名称（Ad-hoc 返回 nil）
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

    /// 从 `codesign -dv --verbose=2` 输出中提取 `TeamIdentifier=`（自动忽略 `not set`）
    nonisolated static func parseTeamIdentifier(from codesignVerboseOutput: String) -> String? {
        for rawLine in codesignVerboseOutput.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("TeamIdentifier=") {
                let teamID = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !teamID.isEmpty, teamID.lowercased() != "not set" {
                    return teamID
                }
            }
        }
        return nil
    }

    nonisolated static func parseSigningIdentity(from codesignVerboseOutput: String) -> SigningIdentityInfo {
        SigningIdentityInfo(
            authority: parseSigningAuthority(from: codesignVerboseOutput),
            teamIdentifier: parseTeamIdentifier(from: codesignVerboseOutput)
        )
    }

    nonisolated static func isAppleOfficialAuthority(_ authority: String) -> Bool {
        authority.hasPrefix("Developer ID Application:")
            || authority.hasPrefix("Apple Distribution:")
            || authority.hasPrefix("Apple Development:")
    }

    /// 双轨签名过渡裁决：
    /// 1. 若当前运行应用具有官方 `TeamIdentifier`，强制要求新版本具有完全一致的 `TeamIdentifier`（严禁降级为 Ad-hoc 或陌生团队，同时兼容官方证书续期换名）；
    /// 2. 若无 `TeamIdentifier` 但具有 Apple 官方 Authority，同样严禁降级覆盖；
    /// 3. 若当前应用为本机自签名证书（如 `MacAppCleaner Local`），且新包身份不同，指示更新器沿用本机同一证书重签以永久保留 TCC 权限；
    /// 4. 同证书或当前为 Ad-hoc 时直接保留新包签名。
    nonisolated static func validateSigningTransition(
        running: SigningIdentityInfo,
        staged: SigningIdentityInfo
    ) -> SigningTransitionDecision {
        if let runningTeam = running.teamIdentifier, !runningTeam.isEmpty {
            if staged.teamIdentifier == runningTeam {
                return .keepAsIs
            }
            let stagedDesc = staged.teamIdentifier ?? (staged.authority ?? "Ad-hoc 临时签名")
            return .reject(reason: "安全拦截：当前应用团队标识为「\(runningTeam)」，禁止替换为「\(stagedDesc)」的安装包。")
        }

        guard let runningAuthority = running.authority, !runningAuthority.isEmpty else {
            return .keepAsIs
        }
        if runningAuthority == staged.authority {
            return .keepAsIs
        }
        if isAppleOfficialAuthority(runningAuthority) {
            let stagedDesc = staged.authority ?? "Ad-hoc 临时签名"
            return .reject(reason: "安全拦截：当前应用由「\(runningAuthority)」签名，禁止降级或替换为「\(stagedDesc)」的安装包。")
        }
        return .resignWithLocalAuthority(runningAuthority)
    }

    // MARK: - 位置参数化原子替换脚本（含失败自动回滚）

    /// 生成位置参数化替换脚本（通过 `$1..$5` 传入 `OLD_PID`、`TARGET_APP`、`NEW_APP`、`BACKUP_APP`、`STAGE_DIR`，避免路径拼接注入）
    nonisolated static func buildPositionalReplaceScript(relaunchAsUserID: uid_t? = nil) -> String {
        let relaunchCommand: String
        if let uid = relaunchAsUserID {
            relaunchCommand = "/bin/launchctl asuser \(uid) /usr/bin/open -n \"$TARGET_APP\""
        } else {
            relaunchCommand = "/usr/bin/open -n \"$TARGET_APP\""
        }

        return """
        #!/bin/sh
        set -eu

        OLD_PID="$1"
        TARGET_APP="$2"
        NEW_APP="$3"
        BACKUP_APP="$4"
        STAGE_DIR="$5"

        # 1. 等待旧进程完全退出（每 0.2s 轮询，最多 50 次即 10 秒）
        WAIT_COUNT=0
        while /bin/kill -0 "$OLD_PID" 2>/dev/null; do
          WAIT_COUNT=$((WAIT_COUNT + 1))
          if [ "$WAIT_COUNT" -ge 50 ]; then
            break
          fi
          /bin/sleep 0.2
        done

        # 2. 清理残留备份并备份旧版本
        /bin/rm -rf "$BACKUP_APP" 2>/dev/null || true
        if [ -d "$TARGET_APP" ]; then
          /bin/mv "$TARGET_APP" "$BACKUP_APP"
        fi

        # 3. 原子换入新版本；失败立即自动回滚旧版本
        if /bin/mv "$NEW_APP" "$TARGET_APP"; then
          /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
          /bin/rm -rf "$BACKUP_APP" 2>/dev/null || true
          \(relaunchCommand)
          /bin/rm -rf "$STAGE_DIR" 2>/dev/null || true
        else
          if [ -d "$BACKUP_APP" ]; then
            /bin/mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
          fi
          exit 1
        fi
        """
    }

    // MARK: - 更新日志清洗与外部工具调用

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

    /// 并发双管道排空读取（Swift 6 Sendable 安全），杜绝子进程输出超 64KB 导致的管道缓冲区死锁
    nonisolated static func runTool(_ executablePath: String, arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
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
            let outBox = LockedDataBox()
            let errBox = LockedDataBox()

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                outBox.set(outPipe.fileHandleForReading.readDataToEndOfFile())
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                errBox.set(errPipe.fileHandleForReading.readDataToEndOfFile())
                group.leave()
            }

            proc.waitUntilExit()
            group.wait()

            return (
                proc.terminationStatus,
                String(data: outBox.get(), encoding: .utf8) ?? "",
                String(data: errBox.get(), encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
