import Foundation
import Darwin

/// 磁盘空间透视预设扫描目标
enum SpaceLensPreset: String, CaseIterable, Identifiable {
    case userHome = "个人主目录 (~)"
    case userLibrary = "系统数据与资源库 (~/Library)"
    case downloads = "下载目录 (~/Downloads)"
    case applications = "应用程序 (/Applications)"
    case custom = "自定义文件夹..."

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .userHome:     return "house.fill"
        case .userLibrary:  return "building.columns.fill"
        case .downloads:    return "arrow.down.circle.fill"
        case .applications: return "square.grid.2x2.fill"
        case .custom:       return "folder.badge.plus"
        }
    }

    func resolveURL(customURL: URL?) -> URL? {
        let home = NSHomeDirectory()
        switch self {
        case .userHome:
            return URL(fileURLWithPath: home)
        case .userLibrary:
            return URL(fileURLWithPath: "\(home)/Library")
        case .downloads:
            return URL(fileURLWithPath: "\(home)/Downloads")
        case .applications:
            return URL(fileURLWithPath: "/Applications")
        case .custom:
            return customURL
        }
    }
}

/// 空间透视节点类型
enum SpaceLensNodeKind: Equatable {
    case directory
    case package
    case file
    case aggregatedOthers
}

/// 空间透视清理准入状态（面向小白的三态防呆机制）
enum SpaceLensTrashEligibility: Equatable {
    case safeRecommended(hint: String)
    case cautionAllowed(hint: String)
    case locked(reason: String)

    var canTrash: Bool {
        switch self {
        case .safeRecommended, .cautionAllowed:
            return true
        case .locked:
            return false
        }
    }

    var explanation: String {
        switch self {
        case .safeRecommended(let hint), .cautionAllowed(let hint):
            return hint
        case .locked(let reason):
            return reason
        }
    }
}

/// 磁盘空间透视树节点（值语义，支持原位剔除已清理子节点并向上回溯扣减体积）
struct SpaceLensNode: Identifiable, Equatable {
    let id: String
    let url: URL
    let name: String
    var sizeBytes: Int64
    let kind: SpaceLensNodeKind
    var directItemCount: Int
    var children: [SpaceLensNode]
    var isChildrenLoaded: Bool

    var path: String { url.path }

    var isNavigableDirectory: Bool {
        kind == .directory && sizeBytes > 0
    }
}

/// 基于单次 POSIX fts_open (FTS_PHYSICAL | FTS_XDEV) 的高速层级空间透视扫描与安全评估引擎
enum SpaceLensScanner {

    private static let packageExtensions: Set<String> = [
        "app", "framework", "xcframework", "bundle", "plugin", "kext",
        "systemextension", "appex", "photoslibrary", "imovielibrary",
        "fcpbundle", "logicx", "band", "xcodeproj", "xcworkspace",
        "playground", "scnp", "rtfd", "pages", "numbers", "keynote",
        "pvm", "utm", "vmwarevm", "parallels", "vbox", "sparsebundle",
        "agilekeychain", "opvault"
    ]

    /// 校验用户手动选择的自定义透视根目录（拦截 `/`、`/System`、`/dev` 等虚拟或系统根挂载点）
    static func validateScanRoot(_ url: URL) -> String? {
        let std = url.standardizedFileURL.path
        if std.isEmpty || std == "/" {
            return "为避免重复统计 APFS 虚拟快照卷，不支持直接挂载整块根目录 (/)，请选择「个人主目录 (~)」或具体文件夹"
        }
        let blockedPrefixes = ["/System", "/dev", "/private/var/vm", "/Volumes/Recovery", "/cores"]
        for prefix in blockedPrefixes {
            if std == prefix || std.hasPrefix(prefix + "/") {
                return "系统底层虚拟/内核禁区不支持透视扫描 (\(prefix))"
            }
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: std, isDirectory: &isDir), isDir.boolValue else {
            return "目标文件夹不存在或不可访问 (\(std))"
        }
        return nil
    }

    /// 面向小白用户的通俗目录用途解读（帮助判断某个高占用文件夹到底是什么）
    static func plainLanguageExplanation(for node: SpaceLensNode, homeDir: String = NSHomeDirectory()) -> (badge: String, detail: String, isSafeHint: Bool) {
        let std = node.url.standardizedFileURL.path
        let lower = std.lowercased()

        if node.kind == .aggregatedOthers {
            return ("零碎小文件汇总", "由当前目录下大量体积较小的零碎文件合并统计而成，可在访达中打开当前目录查看全部明细。", false)
        }
        if std == "\(homeDir)/Library" {
            return ("macOS「系统数据」核心来源", "软件缓存、微信/钉钉聊天附件、模拟器、Docker 镜像几乎都藏在这里。点击右侧大文件夹继续下钻即可揪出元凶。", false)
        }
        if std.hasPrefix("\(homeDir)/Library/Caches") || std == "/Library/Caches" {
            return ("应用运行纯缓存区", "存放软件临时加速缓存，移入废纸篓不会丢失账号或个人文档，软件下次启动会按需自动重建。", true)
        }
        if std.hasPrefix("\(homeDir)/Library/Logs") || std == "/Library/Logs" {
            return ("运行与崩溃诊断日志", "记录历史报错与调试日志，对日常使用无影响，可放心移入废纸篓释放空间。", true)
        }
        if lower.contains("com.tencent.xinwechat") {
            return ("微信本地聊天与文件缓存储存", "包含微信收发的图片、视频、群文件及聊天记录库。若需瘦身建议优先在「微信 → 设置 → 通用 → 存储空间」内清理。", false)
        }
        if lower.contains("com.alibaba.dingtalkmac") || lower.contains("dingtalk") {
            return ("钉钉本地缓存与聊天文件", "包含钉钉群聊附件与离线缓存数据，建议确认重要办公附件已备份后再清理。", false)
        }
        if lower.contains("com.docker.docker") || lower.contains("orbstack") || lower.contains("/.colima") {
            return ("容器引擎与镜像虚拟磁盘", "Docker / OrbStack 容器与数据库卷镜像，请前往左侧「开发者缓存 → 模拟器与 Docker 空间」无损回收。", false)
        }
        if std.hasPrefix("\(homeDir)/Library/Developer") {
            return ("Xcode 编译缓存与模拟器目录", "包含 DerivedData 构建缓存与 iOS 模拟器实例，可配合「开发者缓存与项目瘦身」模块精准清理。", true)
        }
        if std.hasPrefix("\(homeDir)/Library/Application Support") {
            return ("第三方软件配置与支持数据", "存放各软件的插件、离线资源包与本地数据；已卸载软件留下的目录可清理，在用软件请下钻核对。", false)
        }
        if std.hasPrefix("\(homeDir)/Library/Containers") || std.hasPrefix("\(homeDir)/Library/Group Containers") {
            return ("App Store 沙盒应用数据区", "每个子文件夹对应一款沙盒应用的数据与内部缓存，建议下钻查看具体是哪款应用占用过高。", false)
        }
        if std.hasPrefix("\(homeDir)/Library/Mobile Documents") || std.hasPrefix("\(homeDir)/Library/CloudStorage") {
            return ("iCloud / 云盘本地同步副本", "已自动剔除未下载的云端占位体积，此处显示的是真实缓存在本机硬盘上的云盘文件，已锁定防误删。", false)
        }
        if std.hasPrefix("\(homeDir)/.Trash") {
            return ("系统废纸篓待清空文件", "之前删除但尚未彻底清倒的文件仍占用硬盘空间，可在右上角点击打开废纸篓检查后清倒。", true)
        }
        if node.name == "node_modules" || node.name == ".build" || node.name == "target" {
            return ("开发项目可重建编译/依赖产物", "可通过 npm install / swift build 重新生成的本地构建目录，闲置工程可安全移入废纸篓。", true)
        }
        if node.kind == .package && node.url.pathExtension.lowercased() == "app" {
            return ("macOS 应用程序包 (.app)", "若需彻底卸载该应用及其散落在资源库中的关联残留，建议使用左侧「应用连根卸载」功能一并清除。", false)
        }
        if node.kind == .file {
            return ("独立文件", "已定位到具体单文件，若确认不再需要可直接移入废纸篓（支持在「清理审计日志」一键放回原处）。", false)
        }
        return ("文件夹（点击可继续逐层下钻）", "为防止误删整个个人文件夹，普通目录默认加锁保护；点击下钻即可定位内部真正占空间的大文件。", false)
    }

    /// 评估指定空间透视节点是否允许直接移入废纸篓（严禁整包删除个人文稿目录、钥匙串、云盘或系统核心目录）
    static func trashEligibility(for node: SpaceLensNode, homeDir: String = NSHomeDirectory()) -> SpaceLensTrashEligibility {
        if node.kind == .aggregatedOthers {
            return .locked(reason: "汇总统计条目不支持直接清理，请在访达中打开目录查看零碎文件")
        }

        let stdPath = node.url.standardizedFileURL.path
        let stdHome = URL(fileURLWithPath: homeDir).standardizedFileURL.path

        if stdPath == "\(stdHome)/.Trash" || stdPath.hasPrefix("\(stdHome)/.Trash/") {
            return .locked(reason: "该条目已在废纸篓中，如需彻底释放空间请在访达废纸篓中选择清倒")
        }

        // 1. 先走全局 SafetyGuard 双向白名单 + 黑名单校验
        if SafetyGuard.rejectionReason(for: node.url, homeDir: homeDir) == nil {
            // 额外拦截共享厂商父目录（如 ~/Library/Application Support/Google 或 JetBrains），引导用户下钻一层选具体子产品
            if node.kind == .directory && SafetyGuard.isUnsafeGenericOrVendorName(node.name) {
                return .locked(reason: "「\(node.name)」为多款软件共享厂商父目录，请点击下钻一层选择具体子软件目录")
            }

            if stdPath.hasPrefix("\(stdHome)/Library/Caches/")
                || stdPath.hasPrefix("/Library/Caches/")
                || stdPath.hasPrefix("\(stdHome)/Library/Logs/")
                || stdPath.hasPrefix("/Library/Logs/")
                || stdPath.hasPrefix("\(stdHome)/Library/Saved Application State/")
                || stdPath.hasPrefix("\(stdHome)/Library/Developer/Xcode/DerivedData")
                || stdPath.hasPrefix("\(stdHome)/Library/Developer/CoreSimulator/Caches") {
                return .safeRecommended(hint: "属于纯缓存或日志目录，移入废纸篓不会丢失个人数据，可随时一键放回原处")
            }

            return .cautionAllowed(hint: "通过安全边界校验，移入废纸篓后仍可在「清理审计日志」一键放回原处")
        }

        // 2. 对于不在 ~/Library 白名单内的路径：仅放行非系统区、非密钥库、非版本控制库内的「独立常规单文件」！所有个人文件夹一律加锁防误删整目录！
        guard node.kind == .file else {
            let reason = SafetyGuard.rejectionReason(for: node.url, homeDir: homeDir) ?? "文件夹受防误删保护，请点击下钻定位具体文件"
            return .locked(reason: reason)
        }

        for prefix in SafetyGuard.forbiddenPathPrefixes {
            if stdPath == prefix || stdPath.hasPrefix(prefix + "/") {
                return .locked(reason: "系统保护区文件严禁清理 (\(prefix))")
            }
        }

        let lockedPersonalFilePrefixes = [
            "/Library/",
            "/Applications/",
            "/var/",
            "/private/var/",
            "\(stdHome)/Library/",
            "\(stdHome)/.ssh/",
            "\(stdHome)/.gnupg/",
            "\(stdHome)/.aws/",
            "\(stdHome)/.kube/",
            "\(stdHome)/.Trash/"
        ]
        if lockedPersonalFilePrefixes.contains(where: { stdPath.hasPrefix($0) }) {
            return .locked(reason: "系统资源库、密钥凭证或受保护容器内的非缓存文件已锁定保护")
        }

        let protectedDotFiles: Set<String> = [
            "\(stdHome)/.zshrc", "\(stdHome)/.bashrc", "\(stdHome)/.zprofile",
            "\(stdHome)/.gitconfig", "\(stdHome)/.npmrc", "\(stdHome)/.netrc"
        ]
        if protectedDotFiles.contains(stdPath) {
            return .locked(reason: "终端与开发核心配置文件受硬性保护")
        }

        let lowerComponents = Set(node.url.pathComponents.map { $0.lowercased() })
        if !lowerComponents.isDisjoint(with: [".git", ".svn"]) {
            return .locked(reason: "Git / SVN 版本控制库内部对象禁止单文件删除")
        }

        if SafetyGuard.protectedVaultExtensions.contains(node.url.pathExtension.lowercased()) {
            return .locked(reason: "密码保险箱与钥匙串文件受硬性保护，禁止在空间透视中清理")
        }

        guard let vals = try? node.url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]),
              vals.isRegularFile == true,
              vals.isDirectory != true,
              vals.isPackage != true,
              vals.isSymbolicLink != true else {
            return .locked(reason: "仅允许清理独立普通文件，符号链接与包结构已锁定保护")
        }

        return .cautionAllowed(hint: "个人独立文件，移入系统废纸篓后如误删可在「清理审计日志」一键放回原处")
    }

    /// 执行空间透视单节点安全移入废纸篓（复核准入资格并写入统一审计台账）
    static func moveSpaceLensNodeToTrash(
        _ node: SpaceLensNode,
        homeDir: String = NSHomeDirectory()
    ) -> CleanupExecutionResult {
        let eligibility = trashEligibility(for: node, homeDir: homeDir)
        guard eligibility.canTrash else {
            return CleanupExecutionResult(
                record: nil,
                succeededCount: 0,
                failedItems: [(node.path, eligibility.explanation)],
                freedBytes: 0
            )
        }

        // 若该路径原本就在 SafetyGuard 正向白名单内（含需提权的 /Library/Caches 等），复用主清理管道
        if SafetyGuard.rejectionReason(for: node.url, homeDir: homeDir) == nil {
            let item = LeftoverItem(
                id: node.path,
                url: node.url,
                category: .spaceLensItem,
                confidence: .exact,
                matchReason: "磁盘空间透视定位清理",
                sizeBytes: node.sizeBytes,
                requiresAdmin: SafetyGuard.requiresAdminToModify(node.url),
                isSelected: true
            )
            return CleanerService.moveItemsToTrash(
                items: [item],
                targetName: "空间透视清理：\(node.name)",
                bundleIdentifier: nil,
                operationType: "磁盘空间透视清理"
            )
        }

        // 否则必定是通过严格校验的用户独立常规单文件（零提权直接移入个人废纸篓并记录审计日志）
        let fm = FileManager.default
        guard fm.fileExists(atPath: node.url.path) else {
            return CleanupExecutionResult(record: nil, succeededCount: 0, failedItems: [], freedBytes: 0)
        }

        var resultingURL: NSURL?
        do {
            try fm.trashItem(at: node.url, resultingItemURL: &resultingURL)
            let destPath = (resultingURL as URL?)?.path ?? "\(homeDir)/.Trash/\(node.url.lastPathComponent)"
            let entry = CleanupRecord.TrashedEntry(
                originalPath: node.path,
                trashedPath: destPath,
                category: LeftoverCategory.spaceLensItem.rawValue,
                sizeBytes: node.sizeBytes
            )
            let record = CleanupRecord(
                id: UUID(),
                timestamp: Date(),
                targetName: "空间透视清理：\(node.name)",
                bundleIdentifier: nil,
                operationType: "磁盘空间透视清理",
                totalFreedBytes: node.sizeBytes,
                entries: [entry]
            )
            CleanerService.appendHistoryRecord(record)
            return CleanupExecutionResult(
                record: record,
                succeededCount: 1,
                failedItems: [],
                freedBytes: node.sizeBytes
            )
        } catch {
            return CleanupExecutionResult(
                record: nil,
                succeededCount: 0,
                failedItems: [(node.path, error.localizedDescription)],
                freedBytes: 0
            )
        }
    }

    /// 在内存透视树中原位移除已清理节点，并自动沿父级链扣减释放的字节数与重排占比
    static func removingTrashedNode(targetID: String, from root: SpaceLensNode) -> (updatedRoot: SpaceLensNode, removedBytes: Int64) {
        if root.id == targetID {
            return (root, 0)
        }
        var copy = root
        if let idx = copy.children.firstIndex(where: { $0.id == targetID }) {
            let removed = copy.children[idx].sizeBytes
            copy.children.remove(at: idx)
            copy.sizeBytes = max(0, copy.sizeBytes - removed)
            copy.directItemCount = max(0, copy.directItemCount - 1)
            return (copy, removed)
        }

        for idx in copy.children.indices where copy.children[idx].kind == .directory {
            let sub = removingTrashedNode(targetID: targetID, from: copy.children[idx])
            if sub.removedBytes > 0 {
                copy.children[idx] = sub.updatedRoot
                copy.sizeBytes = max(0, copy.sizeBytes - sub.removedBytes)
                copy.children.sort { $0.sizeBytes > $1.sizeBytes }
                return (copy, sub.removedBytes)
            }
        }
        return (copy, 0)
    }

    /// 将按需深度下钻扫描出的子树嫁接回根透视树中，保证面包屑回退与再次进入完全秒开缓存
    static func graftingLoadedSubtree(_ loadedNode: SpaceLensNode, into root: SpaceLensNode) -> SpaceLensNode {
        if root.id == loadedNode.id {
            return loadedNode
        }
        var copy = root
        for idx in copy.children.indices {
            if copy.children[idx].id == loadedNode.id {
                copy.children[idx] = loadedNode
                return copy
            }
            if loadedNode.id.hasPrefix(copy.children[idx].id + "/") {
                copy.children[idx] = graftingLoadedSubtree(loadedNode, into: copy.children[idx])
                return copy
            }
        }
        return copy
    }

    // MARK: - 单遍 POSIX fts_open 层级目录树构建引擎

    private final class DirectoryFrame {
        let name: String
        let path: String
        let level: Int
        let isPackage: Bool
        let isChildrenComplete: Bool

        var totalBytes: Int64 = 0
        var directItemCount: Int = 0
        var entries: [SpaceLensNode] = []
        var omittedBytes: Int64 = 0
        var omittedCount: Int = 0

        private static let maxKeptEntries = 55
        private static let compactTrigger = 110

        init(name: String, path: String, level: Int, isPackage: Bool, isChildrenComplete: Bool) {
            self.name = name
            self.path = path
            self.level = level
            self.isPackage = isPackage
            self.isChildrenComplete = isChildrenComplete
        }

        func appendChild(_ child: SpaceLensNode) {
            directItemCount += 1
            guard child.sizeBytes > 0 else { return }
            entries.append(child)
            if entries.count >= Self.compactTrigger {
                compactEntries()
            }
        }

        private func compactEntries() {
            guard entries.count > Self.maxKeptEntries else { return }
            entries.sort { $0.sizeBytes > $1.sizeBytes }
            for idx in Self.maxKeptEntries..<entries.count {
                omittedBytes += entries[idx].sizeBytes
                omittedCount += 1
            }
            entries.removeSubrange(Self.maxKeptEntries..<entries.count)
        }

        func finalizeNode() -> SpaceLensNode {
            if isPackage || !isChildrenComplete {
                return SpaceLensNode(
                    id: path,
                    url: URL(fileURLWithPath: path),
                    name: name,
                    sizeBytes: totalBytes,
                    kind: isPackage ? .package : .directory,
                    directItemCount: directItemCount,
                    children: [],
                    isChildrenLoaded: isPackage
                )
            }

            compactEntries()
            entries.sort { $0.sizeBytes > $1.sizeBytes }

            var finalChildren = entries
            if omittedBytes > 0 && omittedCount > 0 {
                finalChildren.append(
                    SpaceLensNode(
                        id: "\(path)/__aggregated_others__",
                        url: URL(fileURLWithPath: path),
                        name: "其余 \(omittedCount) 个零碎文件/子项",
                        sizeBytes: omittedBytes,
                        kind: .aggregatedOthers,
                        directItemCount: omittedCount,
                        children: [],
                        isChildrenLoaded: true
                    )
                )
            }

            return SpaceLensNode(
                id: path,
                url: URL(fileURLWithPath: path),
                name: name,
                sizeBytes: totalBytes,
                kind: .directory,
                directItemCount: directItemCount,
                children: finalChildren,
                isChildrenLoaded: true
            )
        }
    }

    /// 未授予「完全磁盘访问权限」时会触发 macOS 连续 TCC 弹窗的受保护子目录集合
    static func tccProtectedSubtreePaths(homeDir: String = NSHomeDirectory()) -> Set<String> {
        let h = URL(fileURLWithPath: homeDir).standardizedFileURL.path
        return [
            "\(h)/Desktop",
            "\(h)/Documents",
            "\(h)/Downloads",
            "\(h)/Pictures/Photos Library.photoslibrary",
            "\(h)/Library/Mobile Documents",
            "\(h)/Library/CloudStorage",
            "\(h)/Library/Calendars",
            "\(h)/Library/Reminders",
            "\(h)/Library/Application Support/AddressBook",
            "\(h)/Library/Application Support/MobileSync",
            "\(h)/Library/Safari",
            "\(h)/Library/Mail",
            "\(h)/Library/Messages",
            "\(h)/Library/Photos",
            "\(h)/Library/Suggestions",
            "\(h)/Library/Biome",
            "\(h)/Library/PersonalizationPortrait",
            "\(h)/Library/HomeKit",
            "\(h)/Library/Accounts"
        ]
    }

    /// 极速扫描目标目录并生成多层可视化空间透视树（默认预构建 5 层深度，超出深度仍 100% 精确汇总字节且支持按需秒级下钻）
    static func scanDirectory(
        at rootURL: URL,
        maxTreeDepth: Int = 5,
        skipTCCProtectedSubtrees: Bool = false,
        shouldCancel: (() -> Bool)? = nil,
        progressHandler: ((Int, Int64) -> Void)? = nil
    ) -> SpaceLensNode? {
        let stdURL = rootURL.standardizedFileURL
        let rootPath = stdURL.path
        guard !rootPath.isEmpty else { return nil }
        let tccBlockedSet: Set<String> = skipTCCProtectedSubtrees ? tccProtectedSubtreePaths() : []

        var st = stat()
        guard lstat(rootPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }

        let rootDisplayName: String = {
            let fmName = FileManager.default.displayName(atPath: rootPath)
            return fmName.isEmpty ? stdURL.lastPathComponent : fmName
        }()

        return SystemResourceThrottle.withDiskIOThrottle {
            rootPath.withCString { cPath -> SpaceLensNode? in
            guard let dupPath = strdup(cPath) else { return nil }
            defer { free(dupPath) }

            var pathArray: [UnsafeMutablePointer<CChar>?] = [dupPath, nil]
            // FTS_PHYSICAL: 绝不穿透符号链接；FTS_NOCHDIR: 线程安全不改进程 cwd；FTS_XDEV: 不跨宗卷挂载边界
            guard let fts = fts_open(&pathArray, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
                return nil
            }
            defer { fts_close(fts) }

            var stack: [DirectoryFrame] = []
            stack.reserveCapacity(maxTreeDepth + 2)

            var scannedFiles: Int = 0
            var scannedBytes: Int64 = 0
            let slashChar = Int32(UInt8(ascii: "/"))
            // macOS <sys/stat.h> SF_DATALESS 标志位（过滤未下载到本地的 iCloud 云端占位虚高体积）
            let sfDatalessFlag: UInt32 = 0x4000_0000

            func popDownToLevel(_ targetMaxCount: Int) {
                while stack.count > targetMaxCount && stack.count > 1 {
                    let completed = stack.removeLast()
                    let node = completed.finalizeNode()
                    stack[stack.count - 1].totalBytes += completed.totalBytes
                    stack[stack.count - 1].appendChild(node)
                }
            }

            while let ent = fts_read(fts) {
                if (scannedFiles & 4095) == 4095, shouldCancel?() == true {
                    return nil
                }

                let info = Int32(ent.pointee.fts_info)
                let level = max(0, Int(ent.pointee.fts_level))

                switch info {
                case FTS_D:
                    if level == 0 {
                        stack.removeAll(keepingCapacity: true)
                        stack.append(
                            DirectoryFrame(
                                name: rootDisplayName,
                                path: rootPath,
                                level: 0,
                                isPackage: false,
                                isChildrenComplete: true
                            )
                        )
                        continue
                    }

                    guard !stack.isEmpty else { continue }

                    // 若祖先已是叶级包（如 .app / .photoslibrary）或已达当前预展开深度上限，不再分配深层节点，直接把后续文件字节累加进栈顶帧
                    if let top = stack.last, (top.isPackage || !top.isChildrenComplete) {
                        if top.level < level {
                            continue
                        }
                    }

                    if stack.count > level {
                        popDownToLevel(level)
                    }

                    guard level == stack.count, let fullPathPtr = ent.pointee.fts_path else {
                        continue
                    }

                    let fullPath = String(cString: fullPathPtr)
                    if fullPath == "/System/Volumes" || fullPath.hasPrefix("/System/Volumes/") {
                        fts_set(fts, ent, FTS_SKIP)
                        continue
                    }
                    if !tccBlockedSet.isEmpty && tccBlockedSet.contains(fullPath) {
                        // 在 fts_read 打开目录句柄前直接跳过，彻底避免 macOS 连续弹出桌面/文稿/下载/日历等 TCC 权限验证框
                        fts_set(fts, ent, FTS_SKIP)
                        continue
                    }

                    let dirName: String = {
                        if let slashPtr = strrchr(fullPathPtr, slashChar) {
                            return String(cString: slashPtr.advanced(by: 1))
                        }
                        return URL(fileURLWithPath: fullPath).lastPathComponent
                    }()

                    let isPkg = isOpaqueLeafDirectory(name: dirName)
                    let childrenComplete = (!isPkg) && (level < maxTreeDepth)
                    stack.append(
                        DirectoryFrame(
                            name: dirName,
                            path: fullPath,
                            level: level,
                            isPackage: isPkg,
                            isChildrenComplete: childrenComplete
                        )
                    )

                case FTS_DP:
                    guard stack.count > 1, let top = stack.last else { continue }
                    if top.level == level {
                        let completed = stack.removeLast()
                        let node = completed.finalizeNode()
                        stack[stack.count - 1].totalBytes += completed.totalBytes
                        stack[stack.count - 1].appendChild(node)
                    }

                case FTS_F, FTS_SL, FTS_SLNONE:
                    guard !stack.isEmpty else { continue }

                    var baseNamePtr: UnsafePointer<CChar>? = nil
                    if let fullPathPtr = ent.pointee.fts_path {
                        if let slashPtr = strrchr(fullPathPtr, slashChar) {
                            baseNamePtr = UnsafePointer(slashPtr.advanced(by: 1))
                        } else {
                            baseNamePtr = UnsafePointer(fullPathPtr)
                        }
                        if let bPtr = baseNamePtr, strcmp(bPtr, ".DS_Store") == 0 {
                            continue
                        }
                    }

                    var fileBytes: Int64 = 0
                    if let statPtr = ent.pointee.fts_statp {
                        if info == FTS_F {
                            if (statPtr.pointee.st_flags & sfDatalessFlag) != 0 {
                                fileBytes = 0
                            } else {
                                let allocated = Int64(statPtr.pointee.st_blocks) * 512
                                let logical = Int64(statPtr.pointee.st_size)
                                fileBytes = allocated > 0 ? allocated : logical
                            }
                        } else {
                            fileBytes = Int64(statPtr.pointee.st_size)
                        }
                    }

                    let topIndex = stack.count - 1
                    stack[topIndex].totalBytes += fileBytes
                    scannedFiles += 1
                    scannedBytes += fileBytes

                    // 若当前直接父目录处于展开层（非 .app 包内部且未超预展开深度），记录单文件以便在右侧明细与饼图中展示
                    if info == FTS_F,
                       fileBytes > 0,
                       stack[topIndex].level == level - 1,
                       !stack[topIndex].isPackage,
                       stack[topIndex].isChildrenComplete,
                       let fullPathPtr = ent.pointee.fts_path {
                        let filePath = String(cString: fullPathPtr)
                        let fileName = baseNamePtr.map { String(cString: $0) } ?? URL(fileURLWithPath: filePath).lastPathComponent
                        stack[topIndex].appendChild(
                            SpaceLensNode(
                                id: filePath,
                                url: URL(fileURLWithPath: filePath),
                                name: fileName,
                                sizeBytes: fileBytes,
                                kind: .file,
                                directItemCount: 0,
                                children: [],
                                isChildrenLoaded: true
                            )
                        )
                    }

                    if (scannedFiles & 8191) == 8191 {
                        progressHandler?(scannedFiles, scannedBytes)
                    }

                default:
                    // FTS_DNR / FTS_ERR / FTS_DC 等异常或无权限目录安全收敛栈深
                    if stack.count > level + 1 {
                        popDownToLevel(level + 1)
                    }
                }
            }

            popDownToLevel(1)
            progressHandler?(scannedFiles, scannedBytes)
            return stack.first?.finalizeNode()
        }
        }
    }

    private static func isOpaqueLeafDirectory(name: String) -> Bool {
        let lower = name.lowercased()
        if lower == ".git" || lower == ".svn" || lower == "node_modules" {
            // .git 和 node_modules 内部往往有数万碎片文件，将其作为独立整体体积块展示既清晰又快 10 倍
            return lower == ".git" || lower == ".svn"
        }
        guard let dotIdx = lower.lastIndex(of: ".") else { return false }
        let ext = String(lower[lower.index(after: dotIdx)...])
        return packageExtensions.contains(ext)
    }
}
