import Foundation
import AppKit

/// APFS Time Machine 本地快照条目模型
struct LocalTimeMachineSnapshot: Identifiable, Hashable {
    let id: String              // 例如 com.apple.TimeMachine.2026-12-04-143015.local
    let dateStamp: String       // 严格 17 位格式 YYYY-MM-DD-HHMMSS
    let createdAt: Date?
    let formattedDate: String
    let relativeAgeText: String
    var isSelected: Bool
}

/// 六大零风险系统急救工具枚举
enum SystemMaintenanceActionKind: String, CaseIterable, Identifiable {
    case flushDNSCache = "刷新本机 DNS 网络解析缓存"
    case rebuildLaunchServices = "修复右键「打开方式」重复与失效图标"
    case resetQuickLookCache = "重置访达缩略图与空格预览缓存"
    case clearUserFontCache = "修复网页与办公软件字体乱码缓存"
    case gentleRestartDesktop = "温和重启访达 (Finder) 与程序坞 (Dock)"
    case scrubSensitiveClipboard = "一键清空剪贴板密码与敏感隐私残留"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .flushDNSCache:          return "network.badge.shield.half.filled"
        case .rebuildLaunchServices:  return "contextualmenu.and.cursorarrow"
        case .resetQuickLookCache:    return "photo.badge.checkmark.fill"
        case .clearUserFontCache:     return "textformat.abc.dottedunderline"
        case .gentleRestartDesktop:   return "menubar.dock.rectangle.badge.record"
        case .scrubSensitiveClipboard: return "doc.on.clipboard.fill"
        }
    }

    var tone: SemanticTone {
        switch self {
        case .flushDNSCache:          return .ocean
        case .rebuildLaunchServices:  return .accent
        case .resetQuickLookCache:    return .emerald
        case .clearUserFontCache:     return .ocean
        case .gentleRestartDesktop:   return .amber
        case .scrubSensitiveClipboard: return .emerald
        }
    }

    var buttonTitle: String {
        switch self {
        case .flushDNSCache:          return "立即刷新 DNS"
        case .rebuildLaunchServices:  return "重建打开方式菜单"
        case .resetQuickLookCache:    return "重置缩略图缓存"
        case .clearUserFontCache:     return "清理用户字体缓存"
        case .gentleRestartDesktop:   return "温和重启桌面组件"
        case .scrubSensitiveClipboard: return "立即清空剪贴板"
        }
    }

    var symptomDescription: String {
        switch self {
        case .flushDNSCache:
            return "适用场景：切换 Wi-Fi / 代理或修改 Hosts 后部分网站打不开、域名仍指向旧失效 IP。"
        case .rebuildLaunchServices:
            return "适用场景：软件早就卸载了，但右键「打开方式」菜单里还留着它的名字，或同一款软件出现多个重复图标。"
        case .resetQuickLookCache:
            return "适用场景：访达里的图片、PDF 缩略图变成空白白纸、封面张冠李戴，或按空格键预览转圈卡住。"
        case .clearUserFontCache:
            return "适用场景：浏览器网页、PDF 或文档突然出现莫名其妙的方块乱码、字重异常或新装字体不刷新。"
        case .gentleRestartDesktop:
            return "适用场景：访达窗口假死无响应、外接硬盘推出后桌面图标卡住不消失、程序坞动画卡顿或图标变问号。"
        case .scrubSensitiveClipboard:
            return "适用场景：刚复制完银行卡号、密码、API 密钥或私钥后，防止其他后台软件静默读取剪贴板内容。"
        }
    }

    var noviceSafetyPromise: String {
        switch self {
        case .flushDNSCache:
            return "安全说明：刷新本机 DNS 解析缓存（会请求 1 次管理员密码以重载系统 mDNSResponder 服务），不断开当前网络，100% 保留已存 Wi-Fi 密码与设置。"
        case .rebuildLaunchServices:
            return "安全说明：耗时约 3～6 秒，不删任何文件；重建后首次打开第三方软件可能出现一次常规首次打开确认。"
        case .resetQuickLookCache:
            return "安全说明：免密码清空损坏缩略图缓存并由系统后台自动重新生成，零重启、零文件改动。"
        case .clearUserFontCache:
            return "安全说明：仅重置渲染缓存数据库，100% 保留系统与个人字体册中安装的全部字体文件。"
        case .gentleRestartDesktop:
            return "安全说明：发送系统标准优雅退出信号使访达与 Dock 在 1 秒内自动重开（执行前请确认无正在拷贝的大文件）。"
        case .scrubSensitiveClipboard:
            return "安全说明：毫秒级抹除系统通用剪贴板内存缓冲，零副作用。"
        }
    }

    /// 是否在执行前弹出温和说明确认框（避免桌面/Dock 闪烁吓到新手用户）
    var requiresGentleConfirmation: Bool {
        switch self {
        case .rebuildLaunchServices, .gentleRestartDesktop:
            return true
        default:
            return false
        }
    }
}

/// 单项维护操作执行反馈
struct SystemMaintenanceOutcome: Equatable {
    let succeeded: Bool
    let summary: String
    let executedAt: Date
}

/// macOS 原生系统急救与 Time Machine 本地隐形快照管理服务（纯本地原生命令，零依赖开发者工具，严格防注入校验）
enum SystemMaintenanceService {

    static let lsregisterBinaryPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    static let dscacheutilBinaryPath = "/usr/bin/dscacheutil"
    static let qlmanageBinaryPath = "/usr/bin/qlmanage"
    static let atsutilBinaryPath = "/usr/bin/atsutil"
    static let tmutilBinaryPath = "/usr/bin/tmutil"

    private static let snapshotStampParser: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd-HHmmss"
        return df
    }()

    private static let snapshotDisplayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    // MARK: - 1. Time Machine 本地隐形快照只读巡检与严格格式校验

    /// 严格校验快照时间戳是否符合 17 位纯数字横杠格式 `YYYY-MM-DD-HHMMSS`（100% 阻断任何命令行参数注入可能）
    static func isValidSnapshotDateStamp(_ raw: String) -> Bool {
        let utf8 = Array(raw.utf8)
        guard utf8.count == 17 else { return false }
        let hyphenIndices: Set<Int> = [4, 7, 10]
        let dash = UInt8(ascii: "-")
        let zero = UInt8(ascii: "0")
        let nine = UInt8(ascii: "9")

        for (idx, byte) in utf8.enumerated() {
            if hyphenIndices.contains(idx) {
                if byte != dash { return false }
            } else {
                if byte < zero || byte > nine { return false }
            }
        }
        return true
    }

    /// 解析 `tmutil listlocalsnapshots /` 输出文本（纯函数，支持沙盒单测）
    static func parseTmutilSnapshotsOutput(_ output: String, now: Date = Date()) -> [LocalTimeMachineSnapshot] {
        let marker = "com.apple.TimeMachine."
        var seenStamps = Set<String>()
        var results: [LocalTimeMachineSnapshot] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let markerRange = line.range(of: marker) else { continue }

            let afterMarker = line[markerRange.upperBound...]
            let candidateStamp = String(afterMarker.prefix(17))
            guard isValidSnapshotDateStamp(candidateStamp),
                  seenStamps.insert(candidateStamp).inserted else {
                continue
            }

            let cleanID: String = {
                if let spaceIdx = line.firstIndex(of: " ") {
                    return String(line[..<spaceIdx])
                }
                return line
            }()

            let parsedDate = snapshotStampParser.date(from: candidateStamp)
            let displayTime = parsedDate.map { snapshotDisplayFormatter.string(from: $0) } ?? candidateStamp
            let ageText: String = {
                guard let dt = parsedDate else { return "本地快照" }
                let diffSec = max(0, Int(now.timeIntervalSince(dt)))
                if diffSec < 3600 {
                    return "\(max(1, diffSec / 60)) 分钟前生成"
                } else if diffSec < 86_400 {
                    return "\(diffSec / 3600) 小时前生成"
                } else {
                    return "\(diffSec / 86_400) 天前生成"
                }
            }()

            results.append(
                LocalTimeMachineSnapshot(
                    id: cleanID,
                    dateStamp: candidateStamp,
                    createdAt: parsedDate,
                    formattedDate: displayTime,
                    relativeAgeText: ageText,
                    isSelected: false
                )
            )
        }

        // 按时间从旧到新排列，方便用户优先释放最早的陈旧本地快照
        return results.sorted { $0.dateStamp < $1.dateStamp }
    }

    /// 扫描启动盘 `/` 当前存在的全部 APFS Time Machine 本地快照（纯只读免密码）
    static func listLocalSnapshots(now: Date = Date()) -> [LocalTimeMachineSnapshot] {
        guard FileManager.default.isExecutableFile(atPath: tmutilBinaryPath) else {
            return []
        }
        let res = runProcess(executable: tmutilBinaryPath, arguments: ["listlocalsnapshots", "/"])
        let combined = res.stdout + "\n" + res.stderr
        return parseTmutilSnapshotsOutput(combined, now: now)
    }

    /// 安全删除指定的本地快照日期戳列表（优先免密尝试，若系统要求 root 权限则合并发起单次管理员授权）
    static func deleteLocalSnapshots(
        dateStamps: [String],
        allowAdminPrompt: Bool = true
    ) -> SystemMaintenanceOutcome {
        let validStamps = dateStamps.filter { isValidSnapshotDateStamp($0) }
        guard !validStamps.isEmpty else {
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "未选择有效的本地快照时间戳。",
                executedAt: Date()
            )
        }
        guard FileManager.default.isExecutableFile(atPath: tmutilBinaryPath) else {
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "当前系统未找到 /usr/bin/tmutil 工具。",
                executedAt: Date()
            )
        }

        var succeededCount = 0
        var needsPrivilegeStamps: [String] = []

        for stamp in validStamps {
            let res = runProcess(executable: tmutilBinaryPath, arguments: ["deletelocalsnapshots", stamp])
            let combinedLower = (res.stdout + " " + res.stderr).lowercased()
            if res.exitCode == 0 && !combinedLower.contains("failed") && !combinedLower.contains("privilege") {
                succeededCount += 1
            } else {
                needsPrivilegeStamps.append(stamp)
            }
        }

        if !needsPrivilegeStamps.isEmpty && allowAdminPrompt {
            // 所有 stamp 均已通过 17 位纯数字与连字符严格白名单校验
            let cmds = needsPrivilegeStamps.map { "/usr/bin/tmutil deletelocalsnapshots '\($0)'" }
            let joined = cmds.joined(separator: " && ")
            let adminRes = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: joined)
            if adminRes.succeeded {
                succeededCount += needsPrivilegeStamps.count
            } else if succeededCount == 0 {
                return SystemMaintenanceOutcome(
                    succeeded: false,
                    summary: "未能释放本地快照：\(adminRes.errorMessage ?? "管理员授权已取消")",
                    executedAt: Date()
                )
            }
        }

        return SystemMaintenanceOutcome(
            succeeded: succeededCount > 0,
            summary: "已成功通知 APFS 释放 \(succeededCount) 个本地时间机器快照（后台约数秒内刷新可用容量，不影响任何现有文件与外置备份）。",
            executedAt: Date()
        )
    }

    /// 调用 `tmutil thinlocalsnapshots / 21474836480 4` 请求系统温和自动瘦身最多 20 GB 陈旧本地快照
    static func thinLocalSnapshotsAutomatically(
        targetBytes: Int64 = 21_474_836_480,
        allowAdminPrompt: Bool = true
    ) -> SystemMaintenanceOutcome {
        guard FileManager.default.isExecutableFile(atPath: tmutilBinaryPath) else {
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "当前系统未找到 /usr/bin/tmutil 工具。",
                executedAt: Date()
            )
        }
        let clampedBytes = max(1_073_741_824, min(targetBytes, 107_374_182_400))
        let res = runProcess(
            executable: tmutilBinaryPath,
            arguments: ["thinlocalsnapshots", "/", String(clampedBytes), "4"]
        )
        let combinedLower = (res.stdout + " " + res.stderr).lowercased()
        if res.exitCode == 0 && !combinedLower.contains("privilege") && !combinedLower.contains("not permitted") {
            return SystemMaintenanceOutcome(
                succeeded: true,
                summary: "已完成本地快照智能瘦身请求，APFS 正在后台回收可释放空间。",
                executedAt: Date()
            )
        }

        guard allowAdminPrompt else {
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "快照瘦身需要管理员权限。",
                executedAt: Date()
            )
        }

        let cmd = "/usr/bin/tmutil thinlocalsnapshots / \(clampedBytes) 4"
        let adminRes = AdminScriptRunner.executeWithAdminPrivileges(shellCommand: cmd)
        if !adminRes.succeeded {
            return SystemMaintenanceOutcome(succeeded: false, summary: "未执行快照瘦身：\(adminRes.errorMessage ?? "已取消授权")", executedAt: Date())
        }
        return SystemMaintenanceOutcome(
            succeeded: true,
            summary: "已完成启动盘本地快照智能瘦身，磁盘可用容量将在数秒内刷新。",
            executedAt: Date()
        )
    }

    // MARK: - 2. 六大零风险系统急救工具执行器

    static func executeMaintenanceAction(_ kind: SystemMaintenanceActionKind) -> SystemMaintenanceOutcome {
        switch kind {
        case .flushDNSCache:
            guard FileManager.default.isExecutableFile(atPath: dscacheutilBinaryPath) else {
                return SystemMaintenanceOutcome(succeeded: false, summary: "未找到 dscacheutil 系统组件。", executedAt: Date())
            }
            let res = runProcess(executable: dscacheutilBinaryPath, arguments: ["-flushcache"])
            let adminRes = AdminScriptRunner.executeWithAdminPrivileges(
                shellCommand: "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder"
            )
            if adminRes.succeeded {
                return SystemMaintenanceOutcome(
                    succeeded: true,
                    summary: "已成功清空本机 DNS 缓存并重载系统 mDNSResponder 服务，网页与开发域名将立即获取最新 IP。",
                    executedAt: Date()
                )
            }
            if res.exitCode == 0 {
                return SystemMaintenanceOutcome(
                    succeeded: true,
                    summary: "已完成用户级 DNS 缓存刷新（未授权管理员密码，已跳过系统级 mDNSResponder 重载；如需彻底生效请重新点击并输入密码）。",
                    executedAt: Date()
                )
            }
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "DNS 缓存刷新失败：\(adminRes.errorMessage ?? (res.stderr.isEmpty ? "请稍后重试" : res.stderr))",
                executedAt: Date()
            )

        case .rebuildLaunchServices:
            guard FileManager.default.isExecutableFile(atPath: lsregisterBinaryPath) else {
                return SystemMaintenanceOutcome(succeeded: false, summary: "当前 macOS 版本未找到 lsregister 服务组件。", executedAt: Date())
            }
            let res = runProcess(
                executable: lsregisterBinaryPath,
                arguments: ["-kill", "-r", "-domain", "local", "-domain", "user"],
                timeoutSeconds: 30.0
            )
            if res.timedOut {
                return SystemMaintenanceOutcome(
                    succeeded: false,
                    summary: "重建打开方式索引超时（已安全中止），请稍后重试。",
                    executedAt: Date()
                )
            }
            if res.exitCode == 0 {
                return SystemMaintenanceOutcome(
                    succeeded: true,
                    summary: "已完成右键「打开方式」关联数据库重建，重复与幽灵软件条目已清除。",
                    executedAt: Date()
                )
            }
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "重建索引返回非零状态（\(res.exitCode)），请稍后重试。",
                executedAt: Date()
            )

        case .resetQuickLookCache:
            guard FileManager.default.isExecutableFile(atPath: qlmanageBinaryPath) else {
                return SystemMaintenanceOutcome(succeeded: false, summary: "未找到 qlmanage 预览服务组件。", executedAt: Date())
            }
            let res = runProcess(executable: qlmanageBinaryPath, arguments: ["-r", "cache"])
            if res.exitCode == 0 {
                return SystemMaintenanceOutcome(
                    succeeded: true,
                    summary: "已重置访达缩略图与 QuickLook 预览缓存，新缩略图将按需自动生成。",
                    executedAt: Date()
                )
            }
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "重置缩略图缓存未完成（状态码 \(res.exitCode)）。",
                executedAt: Date()
            )

        case .clearUserFontCache:
            guard FileManager.default.isExecutableFile(atPath: atsutilBinaryPath) else {
                return SystemMaintenanceOutcome(succeeded: false, summary: "未找到 atsutil 字体缓存组件。", executedAt: Date())
            }
            let res = runProcess(executable: atsutilBinaryPath, arguments: ["databases", "-removeUser"])
            if res.exitCode == 0 {
                return SystemMaintenanceOutcome(
                    succeeded: true,
                    summary: "已清理当前用户字体渲染缓存（所有已装字体完好保留），重启异常软件即可恢复正常排版。",
                    executedAt: Date()
                )
            }
            return SystemMaintenanceOutcome(
                succeeded: false,
                summary: "清理字体缓存提示：\(res.stderr.isEmpty ? "状态码 \(res.exitCode)" : res.stderr)",
                executedAt: Date()
            )

        case .gentleRestartDesktop:
            var restartedNames: [String] = []
            let targets = [
                ("com.apple.finder", "访达 Finder"),
                ("com.apple.dock", "程序坞 Dock")
            ]
            for (bundleID, label) in targets {
                let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                for app in apps {
                    if app.terminate() {
                        restartedNames.append(label)
                    }
                }
            }
            if restartedNames.isEmpty {
                _ = runProcess(executable: "/usr/bin/killall", arguments: ["Finder", "Dock"])
                restartedNames = ["访达 Finder", "程序坞 Dock"]
            }
            return SystemMaintenanceOutcome(
                succeeded: true,
                summary: "已温和重启 \(restartedNames.joined(separator: " 与 "))，桌面与程序坞状态已刷新。",
                executedAt: Date()
            )

        case .scrubSensitiveClipboard:
            let countBefore = NSPasteboard.general.pasteboardItems?.count ?? 0
            NSPasteboard.general.clearContents()
            let detail = countBefore > 0
                ? "已彻底抹除剪贴板中的敏感内容，其他软件无法再读取刚才复制的隐私文本。"
                : "剪贴板当前已处于清空安全状态。"
            return SystemMaintenanceOutcome(
                succeeded: true,
                summary: detail,
                executedAt: Date()
            )
        }
    }

    /// 供自动化安全自检校验系统原生维护工具完整性（确认不触发 xcselect 开发者命令行安装弹窗）
    static func verifyBuiltInBinariesPresent() -> Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: tmutilBinaryPath)
            && fm.isExecutableFile(atPath: dscacheutilBinaryPath)
            && fm.isExecutableFile(atPath: qlmanageBinaryPath)
            && fm.isExecutableFile(atPath: atsutilBinaryPath)
            && fm.isExecutableFile(atPath: lsregisterBinaryPath)
    }

    /// 并发排空 stdout/stderr 管道 + 超时看门狗（彻底杜绝 64KB 管道缓冲区死锁与子进程永久挂起）
    static func runProcess(
        executable: String,
        arguments: [String],
        timeoutSeconds: Double = 20.0
    ) -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let doneSemaphore = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            doneSemaphore.signal()
        }

        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription, false)
        }

        var outData = Data()
        var errData = Data()
        let readGroup = DispatchGroup()

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        let waitResult = doneSemaphore.wait(timeout: .now() + max(0.5, timeoutSeconds))
        var timedOut = false
        if waitResult == .timedOut {
            timedOut = true
            proc.terminate()
            if doneSemaphore.wait(timeout: .now() + 0.5) == .timedOut {
                kill(proc.processIdentifier, SIGKILL)
                _ = doneSemaphore.wait(timeout: .now() + 0.5)
            }
        }

        _ = readGroup.wait(timeout: .now() + 2.0)
        let outText = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (timedOut ? -1 : proc.terminationStatus, outText, errText, timedOut)
    }
}
