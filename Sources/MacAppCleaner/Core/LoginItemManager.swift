import Foundation
import ServiceManagement
import AppKit

/// 登录自启状态枚举描述
enum LoginAutoStartState: Equatable {
    case enabled
    case disabled
    case requiresSystemApproval
    case unavailableNotInApplications(reason: String)

    var statusText: String {
        switch self {
        case .enabled:
            return "已开启开机自启"
        case .disabled:
            return "未开启开机自启"
        case .requiresSystemApproval:
            return "待在「系统设置 → 登录项」中允许"
        case .unavailableNotInApplications(let reason):
            return reason
        }
    }

    var isEnabledOrPending: Bool {
        switch self {
        case .enabled, .requiresSystemApproval:
            return true
        case .disabled, .unavailableNotInApplications:
            return false
        }
    }
}

/// 基于 macOS 原生 SMAppService.mainApp 管理开机自动启动与菜单栏静默驻留策略
@MainActor
final class LoginItemManager: ObservableObject {

    static let shared = LoginItemManager()

    private static let silentLaunchKey = "MacAppCleaner.StartSilentlyInMenuBar"
    private static let hideDockWhenClosedKey = "MacAppCleaner.HideDockWhenWindowClosed"

    @Published private(set) var autoStartState: LoginAutoStartState = .disabled
    @Published var startSilentlyInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(startSilentlyInMenuBar, forKey: Self.silentLaunchKey)
        }
    }
    @Published var hideDockWhenWindowClosed: Bool {
        didSet {
            UserDefaults.standard.set(hideDockWhenWindowClosed, forKey: Self.hideDockWhenClosedKey)
        }
    }
    @Published var lastErrorMessage: String? = nil

    private init() {
        self.startSilentlyInMenuBar = UserDefaults.standard.bool(forKey: Self.silentLaunchKey)
        if UserDefaults.standard.object(forKey: Self.hideDockWhenClosedKey) == nil {
            self.hideDockWhenWindowClosed = true
        } else {
            self.hideDockWhenWindowClosed = UserDefaults.standard.bool(forKey: Self.hideDockWhenClosedKey)
        }
        refreshStatus()
    }

    /// 刷新 SMAppService.mainApp 当前向 macOS 注册的真实状态
    func refreshStatus() {
        guard Bundle.main.bundleURL.pathExtension.lowercased() == "app" else {
            autoStartState = .unavailableNotInApplications(reason: "需从打包后的 .app 启动方可注册登录项")
            return
        }

        let service = SMAppService.mainApp
        switch service.status {
        case .enabled:
            autoStartState = .enabled
        case .requiresApproval:
            autoStartState = .requiresSystemApproval
        case .notRegistered:
            autoStartState = .disabled
        case .notFound:
            autoStartState = .disabled
        @unknown default:
            autoStartState = .disabled
        }
    }

    /// 切换开机自动静默驻留菜单栏开关
    func setLaunchAtLogin(_ enabled: Bool) {
        lastErrorMessage = nil
        guard Bundle.main.bundleURL.pathExtension.lowercased() == "app" else {
            lastErrorMessage = "请先通过打包生成的 MacAppCleaner.app 运行，再开启开机自启。"
            refreshStatus()
            return
        }

        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
                // 开启开机自启时，默认联动开启「启动时静默驻留菜单栏」，确保开机不弹窗打扰工作
                startSilentlyInMenuBar = true
                hideDockWhenWindowClosed = true
            } else {
                try service.unregister()
            }
        } catch {
            lastErrorMessage = "设置开机登录项失败（建议先将 MacAppCleaner.app 移入 /Applications 目录后重试）：\(error.localizedDescription)"
        }
        refreshStatus()
    }

    /// 一键打开「系统设置 → 通用 → 登录项与扩展」面板
    func openSystemLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
