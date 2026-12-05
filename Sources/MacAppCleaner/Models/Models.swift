import Foundation
import AppKit

/// 应用卸载列表排序模式
enum AppSortOrder: String, CaseIterable, Identifiable {
    case combinedSizeDesc = "合并总体积（本体 + 残留）"
    case leftoverSizeDesc = "关联残留体积从大到小"
    case bundleSizeDesc = "仅应用本体体积"
    case nameAsc = "名称 A → Z"
    case recentModified = "最近更新"

    var id: String { rawValue }
}

/// 残留匹配配置信度等级
enum MatchConfidence: String, Codable, CaseIterable, Comparable {
    case exact = "精确匹配"
    case high = "高置信关联"
    case heuristic = "疑似关联（建议核对）"

    var defaultSelected: Bool {
        switch self {
        case .exact, .high:
            return true
        case .heuristic:
            return false
        }
    }

    var sortOrder: Int {
        switch self {
        case .exact: return 0
        case .high: return 1
        case .heuristic: return 2
        }
    }

    static func < (lhs: MatchConfidence, rhs: MatchConfidence) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

/// 残留文件所属类别
enum LeftoverCategory: String, Codable, CaseIterable, Identifiable {
    case appBundle = "应用本体 (.app)"
    case appSupport = "应用支持数据 (Application Support)"
    case caches = "缓存文件 (Caches)"
    case preferences = "偏好设置 (Preferences)"
    case containers = "沙盒容器 (Containers)"
    case groupContainers = "共享容器 (Group Containers)"
    case savedState = "窗口状态 (Saved State)"
    case launchAgents = "用户登录项 (LaunchAgents)"
    case launchDaemons = "系统守护进程 (LaunchDaemons)"
    case privilegedHelpers = "特权助手工具 (PrivilegedHelperTools)"
    case httpWebKit = "网络与存储缓存 (HTTP / WebKit)"
    case logsAndCrash = "运行与崩溃日志 (Logs)"
    case pkgReceipts = "安装包收据 (.pkg Receipts)"
    case pkgInstalledPayload = "安装包写入组件 (.pkg Payload)"
    case developerCache = "开发者工具与包管理缓存"
    case projectBuildArtifact = "闲置项目编译与依赖产物"
    case simulatorData = "iOS 模拟器实例与共享缓存"
    case systemJunkCache = "日常应用与沙盒运行缓存"
    case installerPackage = "下载目录残留安装镜像 (.dmg/.pkg)"
    case largeFile = "闲置大体积文件"
    case duplicateFile = "SHA-256 精确重复文件副本"
    case spaceLensItem = "磁盘空间透视定位项"
    case universalBinaryBackup = "架构瘦身前原版备份 (.app)"
    case aiExtensionAndCache = "AI 编辑器冗余旧插件与缓存"
    case localAIModel = "本地大模型与悬空权重块"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .appBundle: return "app.fill"
        case .appSupport: return "externaldrive.fill.badge.person.crop"
        case .caches: return "internaldrive"
        case .preferences: return "slider.horizontal.3"
        case .containers: return "shippingbox.fill"
        case .groupContainers: return "square.stack.3d.up.fill"
        case .savedState: return "macwindow"
        case .launchAgents: return "bolt.horizontal.circle.fill"
        case .launchDaemons: return "gearshape.2.fill"
        case .privilegedHelpers: return "lock.shield.fill"
        case .httpWebKit: return "globe"
        case .logsAndCrash: return "doc.text.fill"
        case .pkgReceipts: return "shippingbox.and.arrow.backward.fill"
        case .pkgInstalledPayload: return "puzzlepiece.extension.fill"
        case .developerCache: return "wrench.and.screwdriver.fill"
        case .projectBuildArtifact: return "folder.fill.badge.gearshape"
        case .simulatorData: return "iphone.gen3"
        case .systemJunkCache: return "wand.and.stars"
        case .installerPackage: return "opticaldiscdrive.fill"
        case .largeFile: return "doc.zipper"
        case .duplicateFile: return "doc.on.doc.fill"
        case .spaceLensItem: return "chart.pie.fill"
        case .universalBinaryBackup: return "cpu.fill"
        case .aiExtensionAndCache: return "puzzlepiece.extension.fill"
        case .localAIModel: return "brain.head.profile"
        }
    }
}

/// 应用通用二进制瘦身列表筛选模式
enum UniversalThinFilterMode: String, CaseIterable, Identifiable {
    case all = "全部双架构应用"
    case eligibleOnly = "可安全瘦身"
    case appStoreShielded = "App Store 自动保护"

    var id: String { rawValue }
}

/// 大文件与重复文件子工作台
enum LargeDuplicateSubTab: String, CaseIterable, Identifiable {
    case largeFiles = "大体积文件雷达"
    case duplicateFiles = "重复文件精准去重"

    var id: String { rawValue }
}

/// 大文件最小体积筛选阈值
enum LargeFileThreshold: Int64, CaseIterable, Identifiable {
    case mb50  = 52_428_800
    case mb100 = 104_857_600
    case mb250 = 262_144_000
    case mb500 = 524_288_000
    case gb1   = 1_073_741_824

    var id: Int64 { rawValue }

    var label: String {
        switch self {
        case .mb50:  return "≥ 50 MB"
        case .mb100: return "≥ 100 MB（推荐）"
        case .mb250: return "≥ 250 MB"
        case .mb500: return "≥ 500 MB"
        case .gb1:   return "≥ 1 GB"
        }
    }
}

/// 大文件媒体与格式归类
enum LargeFileCategory: String, Codable, CaseIterable, Identifiable {
    case videoAndAudio = "视频与影音"
    case diskAndInstaller = "镜像与安装包"
    case archiveBundle = "压缩归档包"
    case documentAndData = "文档与数据集"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .videoAndAudio: return "film.fill"
        case .diskAndInstaller: return "opticaldiscdrive.fill"
        case .archiveBundle: return "doc.zipper"
        case .documentAndData: return "doc.richtext.fill"
        }
    }
}

/// 单条大体积文件扫描结果（默认不勾选，由用户按需确认）
struct LargeFileItem: Identifiable, Hashable {
    let id: String
    let url: URL
    let fileName: String
    let category: LargeFileCategory
    let sizeBytes: Int64
    let lastModified: Date?
    let idleDays: Int
    var isSelected: Bool
    var isHighRiskDataFile: Bool = false

    var path: String { url.path }
}

/// 重复文件组内的单个文件成员
struct DuplicateFileMember: Identifiable, Hashable {
    let id: String
    let url: URL
    let fileName: String
    let lastModified: Date?
    let isRecommendedKeep: Bool
    var isSelected: Bool

    var path: String { url.path }
}

/// 经全量 SHA-256 字节级校验一致的重复文件组（硬性保护：每组至少保留 1 份原件不可全选）
struct DuplicateFileGroup: Identifiable, Hashable {
    let id: String
    let sha256Hex: String
    let displayTitle: String
    let eachSizeBytes: Int64
    var members: [DuplicateFileMember]

    var reclaimableBytes: Int64 {
        Int64(max(0, members.count - 1)) * eachSizeBytes
    }

    var selectedBytes: Int64 {
        Int64(members.filter(\.isSelected).count) * eachSizeBytes
    }
}

/// 日常系统与应用垃圾细分种类
enum SystemJunkKind: String, Codable, CaseIterable, Identifiable {
    case appRuntimeCaches = "第三方应用日常缓存"
    case sandboxContainerCaches = "沙盒应用内部纯缓存"
    case crashAndDiagnosticLogs = "崩溃转储与运行日志"
    case savedWindowStates = "已退出应用窗口快照"
    case downloadedInstallers = "下载目录残留安装包"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .appRuntimeCaches: return "应用缓存"
        case .sandboxContainerCaches: return "沙盒缓存"
        case .crashAndDiagnosticLogs: return "崩溃与日志"
        case .savedWindowStates: return "窗口快照"
        case .downloadedInstallers: return "残留安装包"
        }
    }

    var icon: String {
        switch self {
        case .appRuntimeCaches: return "internaldrive.fill"
        case .sandboxContainerCaches: return "shippingbox.and.arrow.backward.fill"
        case .crashAndDiagnosticLogs: return "doc.text.magnifyingglass"
        case .savedWindowStates: return "macwindow.on.rectangle"
        case .downloadedInstallers: return "opticaldiscdrive.fill"
        }
    }
}

/// 日常垃圾安全清理等级
enum SystemJunkSafetyTier: String, Codable, Comparable {
    case safeAutoReclaim = "纯缓存与诊断日志（推荐清理）"
    case activeAppDefer = "宿主应用运行中（建议退出后再勾）"
    case manualConfirmInstaller = "磁盘安装镜像（默认不勾选 · 确认已装完再勾）"

    var sortOrder: Int {
        switch self {
        case .safeAutoReclaim: return 0
        case .activeAppDefer: return 1
        case .manualConfirmInstaller: return 2
        }
    }

    static func < (lhs: SystemJunkSafetyTier, rhs: SystemJunkSafetyTier) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

/// 单条日常系统与应用垃圾扫描结果
struct SystemJunkItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let kind: SystemJunkKind
    let safetyTier: SystemJunkSafetyTier
    let url: URL
    let sizeBytes: Int64
    let lastModified: Date?
    let requiresAdmin: Bool
    var isSelected: Bool

    var path: String { url.path }
}

/// 开发者模块顶部子工作台切换
enum DevModuleSubTab: String, CaseIterable, Identifiable {
    case globalCaches = "全局包缓存"
    case projectArtifacts = "闲置项目产物"
    case simulatorsAndDocker = "模拟器与 Docker"
    case aiEditorsAndModels = "AI 编辑器与大模型"

    var id: String { rawValue }
}

/// iOS / watchOS / tvOS / visionOS 模拟器设备条目
struct SimulatorDeviceEntry: Identifiable, Hashable {
    let id: String
    let udid: String
    let name: String
    let runtimeDisplayName: String
    let isBooted: Bool
    let isAvailable: Bool
    let lastUsedDate: Date?
    let idleDays: Int?
    let directoryURL: URL
    let sizeBytes: Int64
    var isSelected: Bool

    var statusLabel: String {
        if isBooted { return "运行中（锁定保护）" }
        if !isAvailable { return "系统已淘汰（Unavailable）" }
        if let days = idleDays {
            return days == 0 ? "今日使用过" : "已闲置 \(days) 天"
        }
        return "从未启动 / 闲置"
    }
}

/// 容器引擎虚拟磁盘文件物理占用快照
struct DockerVirtualDiskInfo: Identifiable, Hashable {
    let id: String
    let engineName: String
    let diskURL: URL
    let allocatedPhysicalBytes: Int64
    let logicalCapBytes: Int64
}

/// docker system df 解析行
struct DockerSpaceRow: Identifiable, Hashable {
    let id: String
    let rawType: String
    let localizedTitle: String
    let totalCount: String
    let activeCount: String
    let sizeText: String
    let reclaimableText: String
    let isVolumeWarning: Bool
}

/// 模拟器与 Docker 巡检综合报告
struct SimulatorAndDockerSnapshot {
    var simulators: [SimulatorDeviceEntry]
    let simulatorCachesURL: URL?
    let simulatorCachesBytes: Int64
    var selectSimulatorCaches: Bool
    let hasSimctlCLI: Bool

    let dockerDisks: [DockerVirtualDiskInfo]
    let dockerBinaryPath: String?
    let isDockerDaemonRunning: Bool
    let dockerSpaceRows: [DockerSpaceRow]
}

/// 闲置项目未修改天数筛选阈值
enum StaleDaysThreshold: Int, CaseIterable, Identifiable {
    case days7 = 7
    case days14 = 14
    case days30 = 30
    case days60 = 60
    case days90 = 90
    case includeAll = 0

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .days7: return "闲置 ≥ 7 天"
        case .days14: return "闲置 ≥ 14 天"
        case .days30: return "闲置 ≥ 30 天（推荐）"
        case .days60: return "闲置 ≥ 60 天"
        case .days90: return "闲置 ≥ 90 天"
        case .includeAll: return "显示全部项目（含近期活跃）"
        }
    }
}

/// 本地项目构建产物细分种类
enum ProjectArtifactKind: String, Codable, CaseIterable, Identifiable {
    case nodeModules = "Node.js 依赖 (node_modules)"
    case dotnetBin = ".NET 编译输出 (bin)"
    case dotnetObj = ".NET 中间产物 (obj)"
    case swiftBuild = "SwiftPM 构建 (.build)"
    case frontendCache = "前端框架缓存 (.next / .nuxt)"
    case rustOrJvmTarget = "Rust / JVM 构建 (target / .gradle)"

    var id: String { rawValue }

    var shortBadge: String {
        switch self {
        case .nodeModules: return "node_modules"
        case .dotnetBin: return ".NET bin"
        case .dotnetObj: return ".NET obj"
        case .swiftBuild: return "Swift .build"
        case .frontendCache: return ".next/.nuxt"
        case .rustOrJvmTarget: return "target/.gradle"
        }
    }

    var symbolName: String {
        switch self {
        case .nodeModules: return "shippingbox.fill"
        case .dotnetBin, .dotnetObj: return "cube.box.fill"
        case .swiftBuild: return "swift"
        case .frontendCache: return "globe.americas.fill"
        case .rustOrJvmTarget: return "gearshape.fill"
        }
    }
}

/// 单个本地项目构建产物目录条目
struct ProjectArtifactItem: Identifiable, Hashable {
    let id: String
    let url: URL
    let relativePath: String
    let kind: ProjectArtifactKind
    let markerProof: String
    let sizeBytes: Int64
    var isSelected: Bool

    var path: String { url.path }
}

/// 按所属仓库 / 解决方案根目录聚合的闲置项目构建产物组
struct ProjectArtifactGroup: Identifiable, Hashable {
    let id: String
    let projectName: String
    let projectRootURL: URL
    let lastSourceModifiedDate: Date
    let idleDays: Int
    let isSelfCleanerRepo: Bool
    var items: [ProjectArtifactItem]

    var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedSizeBytes: Int64 {
        items.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    var uniqueKindsSummary: String {
        let badges = Array(Set(items.map(\.kind.shortBadge))).sorted()
        return badges.joined(separator: " + ")
    }
}

/// 开发者专属缓存所属技术生态
enum DevCacheEcosystem: String, Codable, CaseIterable, Identifiable {
    case jetbrains = "JetBrains Rider 与 IDE 家族"
    case swiftAndPods = "SwiftPM / CocoaPods / Xcode"
    case homebrew = "Homebrew 包管理器"
    case nodeFrontend = "npm 与前端包管理缓存"
    case dotnetNuget = ".NET / NuGet 缓存"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .jetbrains: return "hammer.circle.fill"
        case .swiftAndPods: return "swift"
        case .homebrew: return "shippingbox.circle.fill"
        case .nodeFrontend: return "terminal.fill"
        case .dotnetNuget: return "cube.transparent.fill"
        }
    }
}

/// 开发者缓存安全清理层级
enum DevCacheSafetyTier: String, Codable, Comparable {
    case safeReclaim = "安全纯缓存 / 历史旧版（推荐清理）"
    case currentVersionIndex = "当前活跃版本索引缓存（按需勾选）"
    case legacySupportConfig = "历史旧版插件与配置目录（确认已迁移后再勾）"

    var defaultSelected: Bool {
        self == .safeReclaim
    }

    var sortOrder: Int {
        switch self {
        case .safeReclaim: return 0
        case .currentVersionIndex: return 1
        case .legacySupportConfig: return 2
        }
    }

    static func < (lhs: DevCacheSafetyTier, rhs: DevCacheSafetyTier) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

/// 单个开发者缓存扫描结果条目
struct DevCacheItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let ecosystem: DevCacheEcosystem
    let safetyTier: DevCacheSafetyTier
    let url: URL
    let sizeBytes: Int64
    let lastModified: Date?
    let isHostToolRunning: Bool
    var isSelected: Bool

    var path: String { url.path }
}

/// 应用安装来源归类（区分 Mac App Store 官方商店与外部渠道独立安装）
enum AppInstallSource: String, CaseIterable, Identifiable {
    case appStore = "App Store"
    case external = "外部安装"

    var id: String { rawValue }

    var badgeText: String {
        switch self {
        case .appStore: return "App Store"
        case .external: return "外部"
        }
    }

    var fullLabel: String {
        switch self {
        case .appStore: return "App Store 商店"
        case .external: return "外部渠道安装"
        }
    }

    var icon: String {
        switch self {
        case .appStore: return "bag.fill"
        case .external: return "arrow.down.app.fill"
        }
    }
}

/// 应用卸载列表来源筛选模式
enum AppSourceFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case external = "外部安装"
    case appStore = "App Store"

    var id: String { rawValue }
}

/// 已安装（或废纸篓内待清理）的应用模型
struct InstalledApp: Identifiable, Hashable {
    let id: String
    let name: String
    let localizedName: String
    let bundleIdentifier: String
    let version: String
    let executableName: String?
    let bundleURL: URL
    let bundleSizeBytes: Int64
    let lastModified: Date?
    let teamIdentifier: String?
    let signingAuthority: String?
    let isAppleProtected: Bool
    let isInTrash: Bool
    let icon: NSImage

    /// 后台预计算的精确/高置信关联残留体积（不含 .app 本体，避免重复统计）
    var leftoverSizeBytes: Int64? = nil
    var leftoverItemCount: Int? = nil
    /// 是否包含 Contents/_MASReceipt/receipt 商店收据文件
    var hasAppStoreReceipt: Bool = false

    var displayName: String {
        localizedName.isEmpty ? name : localizedName
    }

    /// 判定该应用来自 Mac App Store 还是外部下载安装（DMG / PKG / Homebrew / 官网）
    var installSource: AppInstallSource {
        if hasAppStoreReceipt {
            return .appStore
        }
        if let auth = signingAuthority, auth == "Apple Mac OS Application Signing" {
            return .appStore
        }
        if SafetyGuard.isRemovableAppleAppIdentifier(bundleIdentifier) {
            return .appStore
        }
        return .external
    }

    /// 详情页展示的签名与来源补充说明
    var sourceSigningSummary: String {
        switch installSource {
        case .appStore:
            return "Mac App Store 官方下载"
        case .external:
            if let auth = signingAuthority, auth.hasPrefix("Developer ID Application") {
                return "外部安装 · Apple 公证开发者"
            } else if let tid = teamIdentifier, !tid.isEmpty {
                return "外部安装 · 开发者签名 (\(tid))"
            } else {
                return "外部安装 · 开源 / 本地签名"
            }
        }
    }

    /// 是否属于包含重要本地聊天记录、笔记归档、邮件库或数据库连接配置的高敏数据软件
    var isSensitiveUserDataApp: Bool {
        let bid = bundleIdentifier.lowercased()
        let nm = name.lowercased()
        let sensitiveKeywords = [
            "xinwechat", "wechat", "wework", "tencent.qq", "dingtalk", "feishu", "lark",
            "telegram", "whatsapp", "discord", "thunderbird", "foxmail",
            "navicat", "dbeaver", "sequelace", "tableplus", "datagrip",
            "1password", "bitwarden", "keepass", "enpass",
            "obsidian", "logseq", "notion", "marginnote", "shinyfrog.bear"
        ]
        return sensitiveKeywords.contains { bid.contains($0) || nm.contains($0) }
    }

    /// 「应用本体 + 关联残留」合并总占用体积
    var combinedTotalBytes: Int64 {
        bundleSizeBytes + (leftoverSizeBytes ?? 0)
    }

    static func sortApps(_ apps: [InstalledApp], by order: AppSortOrder) -> [InstalledApp] {
        switch order {
        case .combinedSizeDesc:
            return apps.sorted { lhs, rhs in
                if lhs.combinedTotalBytes != rhs.combinedTotalBytes {
                    return lhs.combinedTotalBytes > rhs.combinedTotalBytes
                }
                return lhs.bundleSizeBytes > rhs.bundleSizeBytes
            }
        case .leftoverSizeDesc:
            return apps.sorted { lhs, rhs in
                let lLeft = lhs.leftoverSizeBytes ?? -1
                let rLeft = rhs.leftoverSizeBytes ?? -1
                if lLeft != rLeft {
                    return lLeft > rLeft
                }
                return lhs.combinedTotalBytes > rhs.combinedTotalBytes
            }
        case .bundleSizeDesc:
            return apps.sorted { $0.bundleSizeBytes > $1.bundleSizeBytes }
        case .nameAsc:
            return apps.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case .recentModified:
            return apps.sorted { ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast) }
        }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(leftoverSizeBytes)
    }

    static func == (lhs: InstalledApp, rhs: InstalledApp) -> Bool {
        lhs.id == rhs.id && lhs.leftoverSizeBytes == rhs.leftoverSizeBytes
    }
}

/// 单个关联残留条目
struct LeftoverItem: Identifiable, Hashable {
    let id: String
    let url: URL
    let category: LeftoverCategory
    let confidence: MatchConfidence
    let matchReason: String
    let sizeBytes: Int64
    let requiresAdmin: Bool
    var isSelected: Bool

    var path: String { url.path }
    var fileName: String { url.lastPathComponent }
}

/// 孤儿残留分组
struct OrphanGroup: Identifiable, Hashable {
    let id: String
    let identifierHint: String
    let displayTitle: String
    var items: [LeftoverItem]
    let hasBrokenLaunchItem: Bool

    var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedSizeBytes: Int64 {
        items.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    var highestConfidence: MatchConfidence {
        items.map(\.confidence).min() ?? .heuristic
    }
}

/// 系统级后台服务与安装收据巡检条目
struct SystemServiceEntry: Identifiable, Hashable {
    enum EntryKind: String {
        case userAgent = "用户代理 (~/Library/LaunchAgents)"
        case systemAgent = "系统代理 (/Library/LaunchAgents)"
        case systemDaemon = "系统守护 (/Library/LaunchDaemons)"
        case privilegedHelper = "特权助手 (/Library/PrivilegedHelperTools)"
        case pkgReceipt = "安装收据 (/var/db/receipts)"
    }

    let id: String
    let label: String
    let kind: EntryKind
    let fileURL: URL
    let companionURLs: [URL]
    let targetExecutablePath: String?
    let executableExists: Bool
    let matchedAppName: String?
    let sizeBytes: Int64
    let requiresAdmin: Bool
    var isSelected: Bool

    var isOrphaned: Bool {
        if kind == .pkgReceipt {
            return matchedAppName == nil
        }
        return !executableExists || matchedAppName == nil
    }
}

/// 清理历史审计记录（支持单条与整批一键原位还原状态持久化，向后兼容旧版 JSON）
struct CleanupRecord: Identifiable, Codable {
    struct TrashedEntry: Codable, Hashable {
        let originalPath: String
        let trashedPath: String
        let category: String
        let sizeBytes: Int64
        var restoredAt: Date? = nil
    }

    let id: UUID
    let timestamp: Date
    let targetName: String
    let bundleIdentifier: String?
    let operationType: String
    let totalFreedBytes: Int64
    var entries: [TrashedEntry]
}

/// 字节体积格式化辅助
enum ByteFormatter {
    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        f.countStyle = .file
        return f
    }()

    static func string(from bytes: Int64) -> String {
        formatter.string(fromByteCount: max(0, bytes))
    }

    /// 供右上角菜单栏紧凑展示的容量文案（如 "162 GB" / "18.4 GB" / "1.2 TB"）
    static func compactDiskString(from bytes: Int64) -> String {
        let clamped = max(0, bytes)
        let gb = Double(clamped) / 1_000_000_000.0
        if gb >= 1000.0 {
            return String(format: "%.2f TB", gb / 1000.0)
        } else if gb >= 100.0 {
            return String(format: "%.0f GB", gb)
        } else if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        } else {
            let mb = Double(clamped) / 1_000_000.0
            return String(format: "%.0f MB", max(1.0, mb))
        }
    }
}
