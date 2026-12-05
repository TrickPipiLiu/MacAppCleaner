import Foundation

/// 线程安全的 AppleScript 管理员提权执行器：强制确保 NSAppleScript 在主线程编译与运行，避免后台线程调用导致崩溃或系统授权框失焦
enum AdminScriptRunner {

    struct Result: Equatable {
        let succeeded: Bool
        let errorMessage: String?
    }

    static func executeWithAdminPrivileges(shellCommand: String) -> Result {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        return execute(appleScriptSource: source)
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
