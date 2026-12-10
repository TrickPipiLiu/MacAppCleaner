import Foundation
import Darwin

/// 线程安全的 AppleScript 管理员提权执行器：
/// 1. 强制确保 NSAppleScript 在主线程编译与运行，避免后台线程调用导致崩溃或系统授权框失焦；
/// 2. 通过 Base64 编码载荷或 0600 独占临时脚本向 /bin/sh 传递命令，彻底阻断文件名含引号/换行/控制字符导致的 AppleScript 字面量逃逸与注入风险。
enum AdminScriptRunner {

    struct Result: Equatable {
        let succeeded: Bool
        let errorMessage: String?
    }

    /// 内联 Base64 载荷最大字符上限（约 48KB 原文）；超出时自动切换为 0600 独占临时脚本以避开 ARG_MAX 限制
    private static let maxInlineBase64Length = 65_536

    /// 校验并构造安全的 AppleScript 提权执行源文本（纯函数，支持单元测试）
    static func buildInlinePrivilegedAppleScriptSource(shellCommand: String) -> String? {
        guard !shellCommand.isEmpty, !shellCommand.utf8.contains(0) else {
            return nil
        }
        let b64 = Data(shellCommand.utf8).base64EncodedString()
        guard !b64.isEmpty, b64.count <= maxInlineBase64Length else {
            return nil
        }
        // Base64 仅包含 [A-Za-z0-9+/=]，无任何引号、反斜杠或换行符，100% 杜绝 AppleScript 字面量注入
        let wrapper = "/usr/bin/printf '%s' '\(b64)' | /usr/bin/base64 -d | /bin/sh"
        return "do shell script \"\(wrapper)\" with administrator privileges"
    }

    static func executeWithAdminPrivileges(shellCommand: String) -> Result {
        guard !shellCommand.isEmpty else {
            return Result(succeeded: false, errorMessage: "空提权命令已拦截")
        }
        guard !shellCommand.utf8.contains(0) else {
            return Result(succeeded: false, errorMessage: "提权命令包含非法空字节，已安全拦截")
        }

        if let inlineSource = buildInlinePrivilegedAppleScriptSource(shellCommand: shellCommand) {
            return execute(appleScriptSource: inlineSource)
        }

        // 超长批处理命令回退：写入 0700 独占临时目录下的 0600 只读脚本文件执行，结束后立即焚毁
        let fm = FileManager.default
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("macappcleaner-priv-\(UUID().uuidString)")
        let scriptURL = tempDir.appendingPathComponent("run.sh")

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            chmod(tempDir.path, 0o700)
            defer { try? fm.removeItem(at: tempDir) }

            let payload = Data(shellCommand.utf8)
            try payload.write(to: scriptURL, options: .atomic)
            chmod(scriptURL.path, 0o600)

            let scriptPath = scriptURL.standardizedFileURL.path
            guard !scriptPath.contains("'"), !scriptPath.contains("\""), !scriptPath.contains("\n"), !scriptPath.contains("\\") else {
                return Result(succeeded: false, errorMessage: "临时提权脚本路径包含非法字符，已安全拦截")
            }

            let source = "do shell script \"/bin/sh -- '\(scriptPath)'\" with administrator privileges"
            return execute(appleScriptSource: source)
        } catch {
            return Result(succeeded: false, errorMessage: "创建临时提权脚本失败：\(error.localizedDescription)")
        }
    }

    static func execute(appleScriptSource: String) -> Result {
        let runOnMain: () -> Result = {
            var errorDict: NSDictionary?
            let script = NSAppleScript(source: appleScriptSource)
            _ = script?.executeAndReturnError(&errorDict)
            if let err = errorDict {
                let msg = (err[NSAppleScript.errorMessage] as? String) ?? "管理员授权已取消或操作受限"
                return Result(succeeded: false, errorMessage: msg)
            }
            return Result(succeeded: true, errorMessage: nil)
        }

        if Thread.isMainThread {
            return runOnMain()
        } else {
            return DispatchQueue.main.sync(execute: runOnMain)
        }
    }
}
