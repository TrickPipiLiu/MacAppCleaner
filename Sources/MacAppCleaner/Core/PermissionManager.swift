import Foundation
import AppKit
import Darwin

/// macOS TCC 完全磁盘访问权限检测与系统设置跳转辅助
enum PermissionManager {

    /// 检测当前进程是否已具备完全磁盘访问权限 (Full Disk Access)
    static func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let home = NSHomeDirectory()

        // 探测真正受 TCC 完全磁盘访问权限保护的目录（移除无 TCC 拦截的 ~/Library/Containers 顶层目录以防误报已授权）
        let probeDirectories = [
            "\(home)/Library/Safari",
            "\(home)/Library/Mail",
            "\(home)/Library/Messages"
        ]

        for path in probeDirectories where fm.fileExists(atPath: path) {
            do {
                _ = try fm.contentsOfDirectory(atPath: path)
                return true
            } catch let error as NSError {
                // NSCocoaErrorDomain 257 = NSFileReadNoPermissionError (TCC 拦截)
                if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError {
                    return false
                }
            }
        }

        // 兜底检查系统或用户 TCC 数据库可读性
        for tccPath in [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(home)/Library/Application Support/com.apple.TCC/TCC.db"
        ] where fm.isReadableFile(atPath: tccPath) {
            return true
        }
        return false
    }

    /// 统计 ~/Library/Containers 中因 TCC 权限受限而无法读取的沙盒容器数量（仅用 access(R_OK) 轻量探测，不列举容器内部文件以防触发 App Data 弹窗）
    static func countProtectedSandboxContainers(homeDir: String = NSHomeDirectory()) -> Int {
        let fm = FileManager.default
        let containersRoot = "\(homeDir)/Library/Containers"
        guard let entries = try? fm.contentsOfDirectory(atPath: containersRoot) else {
            return 0
        }

        var restrictedCount = 0
        for name in entries where !name.hasPrefix(".") {
            let containerPath = "\(containersRoot)/\(name)"
            let dataLib = "\(containerPath)/Data/Library"
            if isPermissionDeniedPath(containerPath) || isPermissionDeniedPath(dataLib) {
                restrictedCount += 1
            }
        }
        return restrictedCount
    }

    private static func isPermissionDeniedPath(_ path: String) -> Bool {
        guard access(path, F_OK) == 0 else { return false }
        if access(path, R_OK) != 0 {
            let code = errno
            return code == EPERM || code == EACCES
        }
        return false
    }

    /// 一键打开「系统设置 → 隐私与安全性 → 完全磁盘访问权限」
    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 在 Finder 中高亮定位当前运行的应用包，方便直接拖入完全磁盘访问权限列表
    static func revealCurrentApplicationInFinder() {
        let bundleURL = Bundle.main.bundleURL
        NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
    }

    /// 直接打开系统「废纸篓」专属访达窗口（带右上角「清倒」栏，而非打开父级用户主目录）
    static func openTrashInFinder() {
        let homeURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let trashURL = (try? FileManager.default.url(
            for: .trashDirectory,
            in: .userDomainMask,
            appropriateFor: homeURL,
            create: false
        )) ?? URL(fileURLWithPath: "\(NSHomeDirectory())/.Trash", isDirectory: true)

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(trashURL, configuration: config) { _, error in
            if error != nil {
                DispatchQueue.main.async {
                    let script = NSAppleScript(source: "tell application \"Finder\"\nopen trash\nactivate\nend tell")
                    script?.executeAndReturnError(nil)
                }
            }
        }
    }

    /// 在 Finder 中高亮定位指定文件；若目标是废纸篓本身或原文件已不在原位，则直接打开废纸篓窗口
    static func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        let stdPath = url.standardizedFileURL.path
        let homeTrashStd = URL(fileURLWithPath: "\(NSHomeDirectory())/.Trash").standardizedFileURL.path

        if stdPath == homeTrashStd || url.lastPathComponent == ".Trash" {
            openTrashInFinder()
            return
        }

        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            openTrashInFinder()
        }
    }
}
