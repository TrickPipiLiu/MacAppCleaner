import Foundation
import AppKit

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

    /// 检测并优雅关闭目标应用进程（严格排除系统核心桌面进程、终端与清理工具自身）
    @MainActor
    static func terminateRunningAppIfNeeded(_ app: InstalledApp) async {
        guard !app.isAppleProtected else { return }
        let targetIDLower = app.bundleIdentifier.lowercased()
        if !targetIDLower.isEmpty && SafetyGuard.protectedRunningProcessBundleIDs.contains(targetIDLower) {
            return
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

        guard !runningMatches.isEmpty else { return }

        for proc in runningMatches {
            _ = proc.terminate()
        }

        try? await Task.sleep(nanoseconds: 900_000_000)

        for proc in runningMatches where !proc.isTerminated {
            _ = proc.forceTerminate()
        }

        try? await Task.sleep(nanoseconds: 300_000_000)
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
        var shellLines: [String] = []

        for (index, item) in items.enumerated() {
            if SafetyGuard.rejectionReason(for: item.url) != nil {
                continue
            }
            let srcPath = item.url.standardizedFileURL.path
            let baseName = item.url.lastPathComponent
            let destPath = "\(trashDir)/\(baseName).trashed-\(stamp)-\(index)"

            if item.category == .launchDaemons || item.category == .launchAgents {
                shellLines.append("/bin/launchctl bootout system \(shellEscape(srcPath)) >/dev/null 2>&1 || true")
            }

            // -n 禁止覆盖废纸篓已有同名文件；chown -Rh 强制仅修改符号链接自身而不穿透修改目标系统文件
            shellLines.append("/bin/mv -n -- \(shellEscape(srcPath)) \(shellEscape(destPath))")
            shellLines.append("/usr/sbin/chown -Rh \(uid):\(gid) -- \(shellEscape(destPath)) >/dev/null 2>&1 || true")
            plannedMoves.append((item, destPath))
        }

        guard !plannedMoves.isEmpty else {
            return ([], items.map { ($0.path, "未通过系统安全白名单校验") })
        }

        let fullCommand = shellLines.joined(separator: " && ")
        let appleScriptSource = "do shell script \(appleScriptStringLiteral(fullCommand)) with administrator privileges"

        var errorDict: NSDictionary?
        let script = NSAppleScript(source: appleScriptSource)
        _ = script?.executeAndReturnError(&errorDict)

        let fm = FileManager.default
        var succeeded: [CleanupRecord.TrashedEntry] = []
        var failed: [(String, String)] = []

        let authErrorMsg: String = {
            if let err = errorDict,
               let msg = err[NSAppleScript.errorMessage] as? String {
                return msg
            }
            return "管理员授权已取消或操作受限"
        }()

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

    private static func appleScriptStringLiteral(_ raw: String) -> String {
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    // MARK: - 历史审计记录读写

    static func loadHistory() -> [CleanupRecord] {
        guard let data = try? Data(contentsOf: historyFileURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CleanupRecord].self, from: data)) ?? []
    }

    static func appendHistoryRecord(_ record: CleanupRecord) {
        var current = loadHistory()
        current.insert(record, at: 0)
        if current.count > 200 {
            current = Array(current.prefix(200))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(current) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }

    static func clearHistory() {
        try? FileManager.default.removeItem(at: historyFileURL)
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
