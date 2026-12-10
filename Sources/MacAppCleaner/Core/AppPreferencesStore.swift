import Foundation

/// 应用侧边栏与功能复杂度展示模式（渐进式披露）
enum WorkspaceExperienceMode: String, CaseIterable, Identifiable {
    case standard = "标准模式"
    case developer = "极客与开发模式"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .standard: return "标准"
        case .developer: return "极客"
        }
    }

    var descriptionText: String {
        switch self {
        case .standard:
            return "聚焦 5 大日常高频清理功能，界面纯净清爽"
        case .developer:
            return "额外解锁开发者专清、通用二进制架构瘦身与后台守护巡检"
        }
    }
}

/// 持久化产品偏好设置与本机开发环境轻量只读探测（零外部命令、零 xcrun 弹窗）
@MainActor
final class AppPreferencesStore: ObservableObject {

    private static let experienceModeKey = "com.trickpipiliu.MacAppCleaner.experienceMode"

    @Published var experienceMode: WorkspaceExperienceMode {
        didSet {
            if oldValue != experienceMode {
                userDefaults.set(experienceMode.rawValue, forKey: Self.experienceModeKey)
            }
        }
    }

    let detectedDeveloperTools: [String]
    private let userDefaults: UserDefaults

    var isDeveloperMode: Bool {
        experienceMode == .developer
    }

    init(
        userDefaults: UserDefaults = .standard,
        homeDir: String = NSHomeDirectory()
    ) {
        self.userDefaults = userDefaults
        let detected = Self.detectDeveloperEnvironment(homeDir: homeDir)
        self.detectedDeveloperTools = detected

        if let saved = userDefaults.string(forKey: Self.experienceModeKey),
           let parsed = WorkspaceExperienceMode(rawValue: saved) {
            self.experienceMode = parsed
        } else {
            self.experienceMode = detected.isEmpty ? .standard : .developer
        }
    }

    /// 纯只读 fileExists 探测常见开发工具目录，绝不执行任何 CLI 或触发系统弹窗
    nonisolated static func detectDeveloperEnvironment(homeDir: String = NSHomeDirectory()) -> [String] {
        let fm = FileManager.default
        let probes: [(name: String, paths: [String])] = [
            ("Xcode", ["/Applications/Xcode.app"]),
            ("Homebrew", ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]),
            ("Docker / OrbStack", ["/Applications/Docker.app", "/Applications/OrbStack.app"]),
            ("Cursor / VS Code", ["/Applications/Cursor.app", "\(homeDir)/.cursor", "\(homeDir)/.vscode"]),
            ("JetBrains IDE", ["\(homeDir)/Library/Application Support/JetBrains"]),
            ("Ollama", ["\(homeDir)/.ollama"])
        ]

        var found: [String] = []
        for probe in probes {
            if probe.paths.contains(where: { fm.fileExists(atPath: $0) }) {
                found.append(probe.name)
            }
        }
        return found
    }

    /// 判定给定侧边栏模块是否仅在「极客与开发模式」下展示
    nonisolated static func isDeveloperOnlySection(_ section: SidebarSection) -> Bool {
        switch section {
        case .developerCaches, .universalThinning, .daemonsAndReceipts:
            return true
        default:
            return false
        }
    }
}
