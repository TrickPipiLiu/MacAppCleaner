import Foundation
import AppKit

/// 高性能文件/应用图标 NSCache 缓存池（消除大列表 120Hz 滚动帧内重复调用 NSWorkspace.shared.icon 导致的 LaunchServices I/O 卡顿）
final class FileIconCache: @unchecked Sendable {

    static let shared = FileIconCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    /// 常见具备独立自定义图标的包/文件后缀，按完整路径缓存；其余普通文件按扩展名共享单份图标
    private static let perPathExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "appex", "xpc",
        "icns", "prefpane", "qlgenerator", "saver", "mdimporter", "pkg", "mpkg"
    ]

    private init() {}

    func icon(forPath path: String, isPackage: Bool = false) -> NSImage {
        let ext = (path as NSString).pathExtension.lowercased()
        let keyString: String
        if isPackage || ext.isEmpty || Self.perPathExtensions.contains(ext) {
            keyString = "path:\(path)"
        } else {
            keyString = "ext:\(ext)"
        }

        let cacheKey = keyString as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        let image = NSWorkspace.shared.icon(forFile: path)
        // 估算单张图标内存成本（约 64KB），便于系统低内存时自动淘汰
        cache.setObject(image, forKey: cacheKey, cost: 65_536)
        return image
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
