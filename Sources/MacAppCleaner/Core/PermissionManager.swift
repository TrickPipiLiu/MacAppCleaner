import Foundation
import AppKit

/// macOS TCC 完全磁盘访问权限检测与系统设置跳转辅助
enum PermissionManager {

    /// 检测当前进程是否已具备完全磁盘访问权限 (Full Disk Access)
    static func hasFullDiskAccess() -> Bool {
        let fm = FileManager.default
        let home = NSHomeDirectory()

        // 探测受 TCC 保护的典型目录读取权限
        let probeDirectories = [
            "\(home)/Library/Safari",
            "\(home)/Library/Containers",
            "\(home)/Library/Mail"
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

        // 兜底检查系统 TCC 数据库可读性
        if fm.isReadableFile(atPath: "/Library/Application Support/com.apple.TCC/TCC.db") {
            return true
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

    /// 在 Finder 中打开用户废纸篓或定位指定路径
    static func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let trashURL = URL(fileURLWithPath: "\(NSHomeDirectory())/.Trash")
            NSWorkspace.shared.open(trashURL)
        }
    }
}
