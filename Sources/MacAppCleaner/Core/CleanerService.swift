import Foundation
import AppKit
import Darwin

/// 清理结果汇总
struct CleanupExecutionResult {
    let record: CleanupRecord?
    let succeededCount: Int
    let failedItems: [(path: String, reason: String)]
    let freedBytes: Int64
}

/// 安全清理执行器：核心会话进程保护、launchctl 优雅停服、100% 废纸篓策略与防软链穿透提权移入
enum CleanerService {

    private static var historyFileURL: URL {
        let fm = FileManager.default
        let supportDir = URL(fileURLWithPath: "\(NSHomeDirectory())/Library/Application Support/MacAppCleaner")
        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        return supportDir.appendingPathComponent("cleanup_history.json")
    }

    /// 检测并优雅关闭目标应用进程（仅发送温和 terminate，绝不静默 forceTerminate 导致未保存文档丢失）
    /// 返回 true 表示目标进程已全部安全退出（或原本未运行）；返回 false 表示仍有进程拒绝退出（已切至前台供用户保存）
    @MainActor
    @discardableResult
    static func terminateRunningAppIfNeeded(_ app: InstalledApp) async -> Bool {
        guard !app.isAppleProtected else { return true }
        let targetIDLower = app.bundleIdentifier.lowercased()
        if !targetIDLower.isEmpty && SafetyGuard.protectedRunningProcessBundleIDs.contains(targetIDLower) {
            return true
        }

        let runningMatches = NSWorkspace.shared.runningApplications.filter { running in
            if let runID = running.bundleIdentifier?.lowercased() {
                if SafetyGuard.protectedRunningProcessBundleIDs.contains(runID) {
                    return false
                }
                if runID.hasPrefix("com.apple.") && !SafetyGuard.isRemovableAppleAppIdentifier(runID) {
                    return false
                }
                if !targetIDLower.isEmpty && runID == targetIDLower {
                    return true
                }
            }
            if let bundleURL = running.bundleURL,
               bundleURL.standardizedFileURL.path == app.bundleURL.standardizedFileURL.path {
                return true
            }
            return false
        }

        guard !runningMatches.isEmpty else { return true }

        for proc in runningMatches {
            _ = proc.terminate()
        }

        // 最长温和等待 1.5 秒（每 150ms 轮询一次），一旦进程全部退出立即放行
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if runningMatches.allSatisfy(\.isTerminated) {
                return true
            }
        }

        let remaining = runningMatches.filter { !$0.isTerminated }
        if remaining.isEmpty {
            return true
        }
        // 切到前台让用户看到未保存文档弹窗，绝不强杀
        for proc in remaining {
            _ = proc.activate()
        }
        return false
    }

    /// 将选中的残留条目全部安全移入废纸篓（双向白名单+黑名单校验，绝不使用 rm -rf）
    static func moveItemsToTrash(
        items: [LeftoverItem],
        targetName: String,
        bundleIdentifier: String?,
        operationType: String
    ) -> CleanupExecutionResult {
        let fm = FileManager.default
        var trashedEntries: [CleanupRecord.TrashedEntry] = []
        var failedItems: [(String, String)] = []
        var privilegedQueue: [LeftoverItem] = []

        let uid = getuid()

        for item in items {
            if let unsafeReason = SafetyGuard.rejectionReason(for: item.url) {
                failedItems.append((item.path, "安全边界拦截：\(unsafeReason)"))
                continue
            }

            guard fm.fileExists(atPath: item.url.path) else {
                continue
            }

            if item.category == .launchAgents && !item.requiresAdmin {
                unloadUserLaunchAgent(plistPath: item.url.path, uid: uid)
            }

            if item.requiresAdmin {
                privilegedQueue.append(item)
                continue
            }

            var resultingURL: NSURL?
            do {
                try fm.trashItem(at: item.url, resultingItemURL: &resultingURL)
                let destPath = (resultingURL as URL?)?.path ?? "\(NSHomeDirectory())/.Trash/\(item.url.lastPathComponent)"
                trashedEntries.append(
                    CleanupRecord.TrashedEntry(
                        originalPath: item.path,
                        trashedPath: destPath,
                        category: item.category.rawValue,
                        sizeBytes: item.sizeBytes
                    )
                )
            } catch {
                privilegedQueue.append(item)
            }
        }

        if !privilegedQueue.isEmpty {
            let privOutcome = movePrivilegedItemsToUserTrash(privilegedQueue)
            trashedEntries.append(contentsOf: privOutcome.succeeded)
            failedItems.append(contentsOf: privOutcome.failed)
        }

        let totalFreed = trashedEntries.reduce(Int64(0)) { $0 + $1.sizeBytes }
        var savedRecord: CleanupRecord?
        if !trashedEntries.isEmpty {
            let record = CleanupRecord(
                id: UUID(),
                timestamp: Date(),
                targetName: targetName,
                bundleIdentifier: bundleIdentifier,
                operationType: operationType,
                totalFreedBytes: totalFreed,
                entries: trashedEntries
            )
            appendHistoryRecord(record)
            savedRecord = record
        }

        return CleanupExecutionResult(
            record: savedRecord,
            succeededCount: trashedEntries.count,
            failedItems: failedItems,
            freedBytes: totalFreed
        )
    }

    private static func unloadUserLaunchAgent(plistPath: String, uid: uid_t) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = ["bootout", "gui/\(uid)", plistPath]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
    }

    /// 单次管理员授权：使用 /bin/mv -n 防覆盖移入 ~/.Trash，并强制使用 chown -Rh (-h 不跟随符号链接！防止目录内恶意软链修改系统文件属主)
    private static func movePrivilegedItemsToUserTrash(
        _ items: [LeftoverItem]
    ) -> (succeeded: [CleanupRecord.TrashedEntry], failed: [(String, String)]) {
        let trashDir = "\(NSHomeDirectory())/.Trash"
        let uid = getuid()
        let gid = getgid()
        let stamp = Int(Date().timeIntervalSince1970)

        var plannedMoves: [(item: LeftoverItem, destPath: String)] = []
        var itemCommands: [String] = []

        for (index, item) in items.enumerated() {
            if SafetyGuard.rejectionReason(for: item.url) != nil {
                continue
            }
            let srcPath = item.url.standardizedFileURL.path
            let baseName = item.url.lastPathComponent
            let destPath = "\(trashDir)/\(baseName).trashed-\(stamp)-\(index)"

            // 每条项目独立执行，避免单条移动失败通过 && 短路导致后续项目全部被跳过
            var stepParts: [String] = []
            if item.category == .launchDaemons || item.category == .launchAgents {
                stepParts.append("/bin/launchctl bootout system \(shellEscape(srcPath)) >/dev/null 2>&1 || true")
            }
            // -n 禁止覆盖废纸篓已有同名文件；chown -Rh 强制仅修改符号链接自身而不穿透修改目标系统文件
            stepParts.append("(/bin/mv -n -- \(shellEscape(srcPath)) \(shellEscape(destPath)) && (/usr/sbin/chown -Rh \(uid):\(gid) -- \(shellEscape(destPath)) >/dev/null 2>&1 || true))")
            itemCommands.append("(\(stepParts.joined(separator: "; ")))")
            plannedMoves.append((item, destPath))
        }

        guard !plannedMoves.isEmpty else {
            return ([], items.map { ($0.path, "未通过系统安全白名单校验") })
        }

        let fullCommand = itemCommands.joined(separator: "; ") + "; true"
        let adminRes = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: fullCommand)

        let fm = FileManager.default
        var succeeded: [CleanupRecord.TrashedEntry] = []
        var failed: [(String, String)] = []
        let authErrorMsg = adminRes.errorMessage ?? "管理员授权已取消或操作受限"

        for plan in plannedMoves {
            if fm.fileExists(atPath: plan.destPath) || !fm.fileExists(atPath: plan.item.url.path) {
                succeeded.append(
                    CleanupRecord.TrashedEntry(
                        originalPath: plan.item.path,
                        trashedPath: plan.destPath,
                        category: plan.item.category.rawValue,
                        sizeBytes: plan.item.sizeBytes
                    )
                )
            } else {
                failed.append((plan.item.path, authErrorMsg))
            }
        }

        return (succeeded, failed)
    }

    private static func shellEscape(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - 历史审计记录读写与「一键放回原处」安全还原引擎

    struct RestoreExecutionResult {
        let restoredTrashPaths: Set<String>
        let restoredCount: Int
        let restoredBytes: Int64
        let failedItems: [(path: String, reason: String)]
        let restoredAnyAppBundle: Bool
    }

    static func loadHistory() -> [CleanupRecord] {
        guard let data = try? Data(contentsOf: historyFileURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CleanupRecord].self, from: data)) ?? []
    }

    static func saveHistory(_ records: [CleanupRecord]) {
        let trimmed = records.count > 200 ? Array(records.prefix(200)) : records
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(trimmed) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }

    static func appendHistoryRecord(_ record: CleanupRecord) {
        var current = loadHistory()
        current.insert(record, at: 0)
        saveHistory(current)
    }

    static func clearHistory() {
        try? FileManager.default.removeItem(at: historyFileURL)
    }

    /// 高危系统级恢复目录前缀（需要 root 权限与属主归位，恢复前必须向用户弹出高危确认对话框）
    static let privilegedSystemRestorePrefixes: [String] = [
        "/Library/LaunchDaemons/",
        "/Library/LaunchAgents/",
        "/Library/PrivilegedHelperTools/",
        "/var/db/receipts/",
        "/private/var/db/receipts/"
    ]

    /// 判断恢复目标是否落入需要 root 提权的高危系统自启或安装收据目录
    static func isPrivilegedSystemRestorePath(_ rawPath: String) -> Bool {
        let std = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let resolved = resolveDestinationPathSafely(std)
        return privilegedSystemRestorePrefixes.contains { prefix in
            std.hasPrefix(prefix) || resolved.hasPrefix(prefix)
        }
    }

    /// 沿父目录链向上定位最深已存在祖先并解析其真实物理路径，防止不存在的目标借父目录符号链接逃逸到系统目录
    static func resolveDestinationPathSafely(_ rawPath: String) -> String {
        let fm = FileManager.default
        let stdURL = URL(fileURLWithPath: rawPath).standardizedFileURL
        var cursor = stdURL
        var trailingComponents: [String] = []

        while cursor.path != "/" && !fm.fileExists(atPath: cursor.path) {
            trailingComponents.append(cursor.lastPathComponent)
            cursor.deleteLastPathComponent()
        }

        var resolved = cursor.resolvingSymlinksInPath()
        for comp in trailingComponents.reversed() {
            resolved.appendPathComponent(comp)
        }
        return resolved.standardizedFileURL.path
    }

    /// 针对清理审计日志的「放回原处」目标路径执行防篡改与防软链逃逸白名单校验（返回 nil 表示安全放行）
    static func validateRestoreDestination(
        originalPath: String,
        category: String,
        homeDir: String = NSHomeDirectory()
    ) -> String? {
        if originalPath.isEmpty || originalPath.contains("\0") {
            return "安全拦截：目标路径为空或包含非法空字节"
        }

        let dstURL = URL(fileURLWithPath: originalPath).standardizedFileURL
        let dstStd = dstURL.path
        guard !dstStd.isEmpty, dstStd != "/" else {
            return "安全拦截：禁止还原至根目录"
        }

        let dstResolved = resolveDestinationPathSafely(dstStd)
        let protectedRoots = SafetyGuard.protectedContainerRoots(homeDir: homeDir)
        if protectedRoots.contains(dstStd) || protectedRoots.contains(dstResolved) {
            return "安全拦截：目标路径命中受保护核心父目录或敏感凭证 (\(dstStd))"
        }

        for prefix in SafetyGuard.forbiddenPathPrefixes {
            if dstStd == prefix || dstStd.hasPrefix(prefix + "/")
                || dstResolved == prefix || dstResolved.hasPrefix(prefix + "/") {
                return "安全拦截：目标路径位于系统核心只读或禁区 (\(prefix))"
            }
        }

        if SafetyGuard.protectedVaultExtensions.contains(dstURL.pathExtension.lowercased()) {
            return "安全拦截：禁止覆盖或还原至密码保险箱与钥匙串数据库 (\(dstStd))"
        }

        // 放行自动化自检夹具路径（仅限系统临时目录及 /private/tmp 下的 macappcleaner-* 沙盒）
        let stdTmp = URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path
        let resolvedTmp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
        let fixturePrefixes = [
            "/private/tmp/macappcleaner-",
            "/tmp/macappcleaner-",
            stdTmp + "/macappcleaner-",
            resolvedTmp + "/macappcleaner-"
        ]
        if fixturePrefixes.contains(where: { dstStd.hasPrefix($0) || dstResolved.hasPrefix($0) }) {
            return nil
        }

        // 1. 常规可清理作用域：通过 SafetyGuard 正向白名单复核
        let resolvedURL = URL(fileURLWithPath: dstResolved)
        if SafetyGuard.rejectionReason(for: resolvedURL, homeDir: homeDir) == nil {
            return nil
        }

        let stdHome = URL(fileURLWithPath: homeDir).standardizedFileURL.path
        let resolvedHome = URL(fileURLWithPath: homeDir).resolvingSymlinksInPath().path

        // 2. 拖放自 ~/Downloads 或 ~/Desktop 的 .app 卸载/瘦身备份（原位置此时已不存在，无法再检查 Contents/Info.plist）
        if (category == LeftoverCategory.appBundle.rawValue || category == LeftoverCategory.universalBinaryBackup.rawValue),
           dstURL.pathExtension.lowercased() == "app",
           !dstStd.dropLast(4).lowercased().contains(".app/") {
            let externalAppRoots = Set([stdHome, resolvedHome].flatMap { ["\($0)/Downloads/", "\($0)/Desktop/"] })
            if externalAppRoots.contains(where: { dstStd.hasPrefix($0) || dstResolved.hasPrefix($0) }) {
                return nil
            }
        }

        // 3. 大文件 / 重复文件 / 空间透视 / 本地工程构建产物：允许还原至用户主目录下非敏感子目录（禁止 ~/Library、~/.Trash、~/.ssh 等）
        let userContentCategories: Set<String> = [
            LeftoverCategory.largeFile.rawValue,
            LeftoverCategory.duplicateFile.rawValue,
            LeftoverCategory.spaceLensItem.rawValue,
            LeftoverCategory.projectBuildArtifact.rawValue
        ]
        if userContentCategories.contains(category) {
            let bannedUserPrefixes = Set([stdHome, resolvedHome].flatMap { h in
                [
                    "\(h)/Library/",
                    "\(h)/.Trash/",
                    "\(h)/.ssh/",
                    "\(h)/.gnupg/",
                    "\(h)/.aws/",
                    "\(h)/.kube/"
                ]
            })
            let insideUserHome = dstResolved.hasPrefix(stdHome + "/") || dstResolved.hasPrefix(resolvedHome + "/")
            let insideExternalVolume = dstResolved.hasPrefix("/Volumes/") && dstResolved != "/Volumes"
            if (insideUserHome || insideExternalVolume)
                && !bannedUserPrefixes.contains(where: { dstStd.hasPrefix($0) || dstResolved.hasPrefix($0) }) {
                return nil
            }
        }

        return "安全拦截：目标路径未通过还原白名单校验 (\(dstStd))"
    }

    /// 将废纸篓中的指定清理条目安全放回原处（严格校验源路径位于废纸篓且非软链、目标通过防篡改白名单校验、禁止覆盖同名新文件、必要时单次提权归位）
    static func restoreEntriesFromTrash(
        entries: [CleanupRecord.TrashedEntry],
        trashRootDir: String = "\(NSHomeDirectory())/.Trash",
        homeDir: String = NSHomeDirectory(),
        allowAdminPrompt: Bool = true
    ) -> RestoreExecutionResult {
        let fm = FileManager.default
        let stdTrashPrefix = URL(fileURLWithPath: trashRootDir).standardizedFileURL.path + "/"
        let resolvedTrashPrefix = URL(fileURLWithPath: trashRootDir).resolvingSymlinksInPath().path + "/"

        var restoredSet = Set<String>()
        var restoredBytes: Int64 = 0
        var restoredApp = false
        var failed: [(String, String)] = []
        var privilegedRestoreQueue: [(entry: CleanupRecord.TrashedEntry, resolvedDst: String)] = []

        for entry in entries where entry.restoredAt == nil {
            guard !entry.trashedPath.contains("\0"), !entry.originalPath.contains("\0") else {
                failed.append((entry.originalPath, "安全拦截：路径包含非法空字节"))
                continue
            }

            let srcURL = URL(fileURLWithPath: entry.trashedPath)
            let srcStd = srcURL.standardizedFileURL.path

            guard srcStd.hasPrefix(stdTrashPrefix) else {
                failed.append((entry.originalPath, "安全拦截：源文件路径不在废纸篓目录内 (\(srcStd))"))
                continue
            }

            // 先用 lstat 检查废纸篓内源对象，严禁还原符号链接（防止篡改历史 JSON 借软链覆盖或迁移系统文件）
            var srcStat = stat()
            guard lstat(srcStd, &srcStat) == 0 else {
                failed.append((entry.originalPath, "该文件已不在废纸篓中（可能已清倒废纸篓或已手动移走）"))
                continue
            }
            if (srcStat.st_mode & S_IFMT) == S_IFLNK {
                failed.append((entry.originalPath, "安全拦截：拒绝还原废纸篓中的符号链接源对象 (\(srcStd))"))
                continue
            }

            let srcResolved = srcURL.resolvingSymlinksInPath().path
            guard srcResolved.hasPrefix(resolvedTrashPrefix) else {
                failed.append((entry.originalPath, "安全拦截：源文件真实路径越出废纸篓边界 (\(srcResolved))"))
                continue
            }

            if let rejectReason = validateRestoreDestination(
                originalPath: entry.originalPath,
                category: entry.category,
                homeDir: homeDir
            ) {
                failed.append((entry.originalPath, rejectReason))
                continue
            }

            let dstResolved = resolveDestinationPathSafely(entry.originalPath)
            let dstURL = URL(fileURLWithPath: dstResolved)
            let isUniversalBackupSwap = (entry.category == LeftoverCategory.universalBinaryBackup.rawValue)
                && dstResolved.lowercased().hasSuffix(".app")

            if !isUniversalBackupSwap {
                guard !fm.fileExists(atPath: dstResolved) else {
                    failed.append((entry.originalPath, "原位置已存在同名新文件，为防覆盖当前数据未自动替换"))
                    continue
                }
            }

            let dstParentURL = dstURL.deletingLastPathComponent()
            do {
                if !fm.fileExists(atPath: dstParentURL.path) {
                    try fm.createDirectory(at: dstParentURL, withIntermediateDirectories: true)
                }

                if isUniversalBackupSwap && fm.fileExists(atPath: dstResolved) {
                    // 原子回滚：先将瘦身后的 .app 移至同目录临时位，再把废纸篓中的原版双架构 .app 归位，成功后移除瘦身版
                    let tempAsideURL = dstParentURL.appendingPathComponent(".macappcleaner-restore-swap-\(UUID().uuidString).app")
                    try fm.moveItem(at: dstURL, to: tempAsideURL)
                    do {
                        try fm.moveItem(at: srcURL, to: dstURL)
                        try? fm.removeItem(at: tempAsideURL)
                    } catch {
                        try? fm.moveItem(at: tempAsideURL, to: dstURL)
                        throw error
                    }
                } else {
                    try fm.moveItem(at: srcURL, to: dstURL)
                }

                restoredSet.insert(entry.trashedPath)
                restoredBytes += entry.sizeBytes
                if dstURL.pathExtension.lowercased() == "app" {
                    restoredApp = true
                }
            } catch {
                if allowAdminPrompt {
                    privilegedRestoreQueue.append((entry, dstResolved))
                } else {
                    failed.append((entry.originalPath, error.localizedDescription))
                }
            }
        }

        if !privilegedRestoreQueue.isEmpty && allowAdminPrompt {
            let discardStamp = Int(Date().timeIntervalSince1970)
            var itemCommands: [String] = []
            for (idx, item) in privilegedRestoreQueue.enumerated() {
                let entry = item.entry
                let srcStd = URL(fileURLWithPath: entry.trashedPath).standardizedFileURL.path
                let dstStd = item.resolvedDst
                let parentStd = URL(fileURLWithPath: dstStd).deletingLastPathComponent().path
                let isUniversalSwap = (entry.category == LeftoverCategory.universalBinaryBackup.rawValue)
                    && dstStd.lowercased().hasSuffix(".app")

                var stepParts: [String] = []
                stepParts.append("/bin/mkdir -p -- \(shellEscape(parentStd))")
                if isUniversalSwap && fm.fileExists(atPath: dstStd) {
                    let tempDiscard = "\(trashRootDir)/.thinned-replaced-\(discardStamp)-\(idx).app"
                    stepParts.append(
                        "/bin/mv -f -- \(shellEscape(dstStd)) \(shellEscape(tempDiscard)) && ((/bin/mv -n -- \(shellEscape(srcStd)) \(shellEscape(dstStd)) && (/bin/rm -rf -- \(shellEscape(tempDiscard)) >/dev/null 2>&1 || true)) || (/bin/mv -f -- \(shellEscape(tempDiscard)) \(shellEscape(dstStd)) >/dev/null 2>&1; false))"
                    )
                } else {
                    stepParts.append("/bin/mv -n -- \(shellEscape(srcStd)) \(shellEscape(dstStd))")
                }

                if isPrivilegedSystemRestorePath(dstStd) {
                    stepParts.append("/usr/sbin/chown -Rh 0:0 -- \(shellEscape(dstStd)) >/dev/null 2>&1 || true")
                }
                itemCommands.append("(\(stepParts.joined(separator: " && ")))")
            }

            let cmd = itemCommands.joined(separator: "; ") + "; true"
            let adminRes = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: cmd)
            let errMsg = adminRes.errorMessage ?? "管理员授权已取消或无写入权限"

            for item in privilegedRestoreQueue {
                let entry = item.entry
                let dstStd = item.resolvedDst
                let srcStd = URL(fileURLWithPath: entry.trashedPath).standardizedFileURL.path
                if fm.fileExists(atPath: dstStd) && !fm.fileExists(atPath: srcStd) {
                    restoredSet.insert(entry.trashedPath)
                    restoredBytes += entry.sizeBytes
                    if dstStd.lowercased().hasSuffix(".app") {
                        restoredApp = true
                    }
                } else {
                    failed.append((entry.originalPath, errMsg))
                }
            }
        }

        return RestoreExecutionResult(
            restoredTrashPaths: restoredSet,
            restoredCount: restoredSet.count,
            restoredBytes: restoredBytes,
            failedItems: failed,
            restoredAnyAppBundle: restoredApp
        )
    }

    /// 专供「大文件与重复文件」模块调用：仅在用户授权扫描目录内，将显式勾选的普通独立文件移入用户废纸篓（零提权、记录完整原路径）
    static func moveExplicitRegularFilesToTrash(
        entries: [(url: URL, category: LeftoverCategory, sizeBytes: Int64)],
        allowedScanRoots: [URL],
        targetName: String,
        operationType: String
    ) -> CleanupExecutionResult {
        let fm = FileManager.default
        var trashedEntries: [CleanupRecord.TrashedEntry] = []
        var failedItems: [(String, String)] = []

        for item in entries {
            if let reason = SafetyGuard.rejectionReasonForUserExplicitFile(for: item.url, allowedScanRoots: allowedScanRoots) {
                failedItems.append((item.url.path, "安全边界拦截：\(reason)"))
                continue
            }
            guard fm.fileExists(atPath: item.url.path) else { continue }

            var resultingURL: NSURL?
            do {
                try fm.trashItem(at: item.url, resultingItemURL: &resultingURL)
                let destPath = (resultingURL as URL?)?.path ?? "\(NSHomeDirectory())/.Trash/\(item.url.lastPathComponent)"
                trashedEntries.append(
                    CleanupRecord.TrashedEntry(
                        originalPath: item.url.path,
                        trashedPath: destPath,
                        category: item.category.rawValue,
                        sizeBytes: item.sizeBytes
                    )
                )
            } catch {
                failedItems.append((item.url.path, error.localizedDescription))
            }
        }

        let totalFreed = trashedEntries.reduce(Int64(0)) { $0 + $1.sizeBytes }
        var savedRecord: CleanupRecord?
        if !trashedEntries.isEmpty {
            let record = CleanupRecord(
                id: UUID(),
                timestamp: Date(),
                targetName: targetName,
                bundleIdentifier: nil,
                operationType: operationType,
                totalFreedBytes: totalFreed,
                entries: trashedEntries
            )
            appendHistoryRecord(record)
            savedRecord = record
        }

        return CleanupExecutionResult(
            record: savedRecord,
            succeededCount: trashedEntries.count,
            failedItems: failedItems,
            freedBytes: totalFreed
        )
    }
}
