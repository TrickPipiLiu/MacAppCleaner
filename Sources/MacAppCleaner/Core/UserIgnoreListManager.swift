import Foundation

/// 忽略白名单条目分类
enum IgnoredTargetKind: String, Codable, CaseIterable, Identifiable {
    case appBundle = "应用永久豁免"
    case cacheOrJunk = "日常缓存与垃圾"
    case orphanGroup = "孤儿残留分组"
    case fileOrDevItem = "开发缓存与大文件"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appBundle:     return "app.badge.checkmark.fill"
        case .cacheOrJunk:   return "wand.and.stars"
        case .orphanGroup:   return "sparkles.rectangle.stack.fill"
        case .fileOrDevItem: return "doc.badge.gearshape.fill"
        }
    }
}

/// 单条永久忽略白名单记录（持久化于 ~/Library/Application Support/MacAppCleaner/ignored_items.json）
struct IgnoredEntry: Identifiable, Codable, Hashable {
    let id: String
    let kind: IgnoredTargetKind
    let title: String
    let canonicalPath: String?
    let bundleIdentifier: String?
    let customKey: String?
    let note: String
    let addedAt: Date

    var displaySubtitle: String {
        if let path = canonicalPath, !path.isEmpty {
            return path
        }
        if let bid = bundleIdentifier, !bid.isEmpty {
            return bid
        }
        return customKey ?? id
    }
}

/// 用户自定义永久忽略白名单引擎（线程安全，支持在独立 JSON 路径下进行零副作用沙盒回归测试）
final class UserIgnoreListManager: @unchecked Sendable {

    static let shared = UserIgnoreListManager()

    private let lock = NSLock()
    private let storageURL: URL
    private var entries: [IgnoredEntry] = []
    private var exactKeySet: Set<String> = []
    private var ignoredBundleIDs: Set<String> = []
    private var ignoredCanonicalPaths: Set<String> = []

    init(storageURL: URL? = nil) {
        if let customURL = storageURL {
            self.storageURL = customURL
        } else {
            let supportDir = URL(fileURLWithPath: "\(NSHomeDirectory())/Library/Application Support/MacAppCleaner")
            try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            self.storageURL = supportDir.appendingPathComponent("ignored_items.json")
        }
        reloadFromDisk()
    }

    func allEntries() -> [IgnoredEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    /// 校验路径是否允许加入个人忽略白名单（防止新手误把整个 /Applications 或 ~/Library/Caches 根目录整盘屏蔽）
    static func validationErrorForIgnoring(url: URL?, homeDir: String = NSHomeDirectory()) -> String? {
        guard let url else { return nil }
        let stdPath = url.standardizedFileURL.path
        let resolvedPath = url.resolvingSymlinksInPath().path
        if stdPath.isEmpty || stdPath == "/" {
            return "禁止将系统根目录加入忽略列表"
        }
        let protectedContainers = SafetyGuard.protectedContainerRoots(homeDir: homeDir)
        if protectedContainers.contains(stdPath) || protectedContainers.contains(resolvedPath) {
            return "禁止将顶级父容器目录整盘忽略，请针对具体应用或子目录添加忽略"
        }
        return nil
    }

    /// 判断目标路径、Bundle ID 或分组键是否命中永久忽略白名单
    func isIgnored(
        url: URL? = nil,
        bundleIdentifier: String? = nil,
        customKey: String? = nil
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if entries.isEmpty {
            return false
        }

        if let key = customKey?.lowercased(), !key.isEmpty, exactKeySet.contains(key) {
            return true
        }

        if let bid = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !bid.isEmpty,
           ignoredBundleIDs.contains(bid) {
            return true
        }

        if let url {
            let stdPath = url.standardizedFileURL.path
            let canonical = url.resolvingSymlinksInPath().path
            if ignoredCanonicalPaths.contains(stdPath) || ignoredCanonicalPaths.contains(canonical) {
                return true
            }
            for ignoredDir in ignoredCanonicalPaths {
                if stdPath.hasPrefix(ignoredDir + "/") || canonical.hasPrefix(ignoredDir + "/") {
                    return true
                }
            }
        }

        return false
    }

    /// 添加一条永久忽略规则并原子落盘
    @discardableResult
    func addIgnore(
        kind: IgnoredTargetKind,
        title: String,
        url: URL? = nil,
        bundleIdentifier: String? = nil,
        customKey: String? = nil,
        note: String,
        homeDir: String = NSHomeDirectory()
    ) -> Bool {
        if let err = Self.validationErrorForIgnoring(url: url, homeDir: homeDir) {
            _ = err
            return false
        }

        let cleanBundleID: String? = {
            guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !raw.isEmpty else { return nil }
            return raw
        }()

        let cleanPath: String? = {
            guard let url else { return nil }
            let resolved = url.resolvingSymlinksInPath().path
            return resolved.isEmpty ? url.standardizedFileURL.path : resolved
        }()

        let cleanCustomKey: String? = {
            guard let raw = customKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !raw.isEmpty else { return nil }
            return raw
        }()

        let entryID: String = {
            if let key = cleanCustomKey {
                return key
            }
            if kind == .appBundle, let bid = cleanBundleID {
                return "bundle:\(bid)"
            }
            if let path = cleanPath {
                return "path:\(path)"
            }
            if let bid = cleanBundleID {
                return "bundle:\(bid)"
            }
            return UUID().uuidString
        }()

        let newEntry = IgnoredEntry(
            id: entryID,
            kind: kind,
            title: title,
            canonicalPath: cleanPath,
            bundleIdentifier: cleanBundleID,
            customKey: cleanCustomKey,
            note: note,
            addedAt: Date()
        )

        lock.lock()
        entries.removeAll { $0.id == entryID }
        entries.insert(newEntry, at: 0)
        rebuildIndexesLocked()
        let snapshot = entries
        lock.unlock()

        persistSnapshot(snapshot)
        return true
    }

    /// 按 ID 移除单条忽略记录
    func removeIgnore(id: String) {
        lock.lock()
        entries.removeAll { $0.id == id }
        rebuildIndexesLocked()
        let snapshot = entries
        lock.unlock()
        persistSnapshot(snapshot)
    }

    /// 当用户主动拖入某应用要求连根卸载时，自动解除该应用的忽略屏蔽（若存在），返回是否发生了自动解除
    @discardableResult
    func removeAppIgnoreIfPresent(bundleURL: URL, bundleIdentifier: String) -> Bool {
        let canonical = bundleURL.resolvingSymlinksInPath().path
        let std = bundleURL.standardizedFileURL.path
        let lowerBid = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        lock.lock()
        let beforeCount = entries.count
        entries.removeAll { item in
            if !lowerBid.isEmpty, item.bundleIdentifier == lowerBid {
                return true
            }
            if let p = item.canonicalPath, (p == canonical || p == std) {
                return true
            }
            return false
        }
        let changed = entries.count != beforeCount
        if changed {
            rebuildIndexesLocked()
        }
        let snapshot = entries
        lock.unlock()

        if changed {
            persistSnapshot(snapshot)
        }
        return changed
    }

    /// 清空全部个人忽略白名单
    func clearAll() {
        lock.lock()
        entries.removeAll()
        rebuildIndexesLocked()
        lock.unlock()
        try? FileManager.default.removeItem(at: storageURL)
    }

    func reloadFromDisk() {
        let loaded: [IgnoredEntry]
        if let data = try? Data(contentsOf: storageURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            loaded = (try? decoder.decode([IgnoredEntry].self, from: data)) ?? []
        } else {
            loaded = []
        }

        lock.lock()
        entries = loaded
        rebuildIndexesLocked()
        lock.unlock()
    }

    private func rebuildIndexesLocked() {
        exactKeySet.removeAll(keepingCapacity: true)
        ignoredBundleIDs.removeAll(keepingCapacity: true)
        ignoredCanonicalPaths.removeAll(keepingCapacity: true)

        for entry in entries {
            exactKeySet.insert(entry.id.lowercased())
            if let key = entry.customKey?.lowercased(), !key.isEmpty {
                exactKeySet.insert(key)
            }
            if let bid = entry.bundleIdentifier?.lowercased(), !bid.isEmpty {
                ignoredBundleIDs.insert(bid)
            }
            if let path = entry.canonicalPath, !path.isEmpty {
                ignoredCanonicalPaths.insert(path)
                let std = URL(fileURLWithPath: path).standardizedFileURL.path
                ignoredCanonicalPaths.insert(std)
            }
        }
    }

    private func persistSnapshot(_ snapshot: [IgnoredEntry]) {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
