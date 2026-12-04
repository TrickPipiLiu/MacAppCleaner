import SwiftUI
import AppKit

struct MenuBarContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var loginItemManager: LoginItemManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("MacAppCleaner · 菜单栏常驻守护")
                .font(.headline)

            Text(viewModel.trashWatcher.isMonitoring
                 ? "废纸篓监听中 · \(loginItemManager.autoStartState.statusText)"
                 : "废纸篓监听已暂停 · \(loginItemManager.autoStartState.statusText)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Toggle("开机自动静默驻留菜单栏", isOn: Binding(
                get: { loginItemManager.autoStartState.isEnabledOrPending },
                set: { newValue in
                    loginItemManager.setLaunchAtLogin(newValue)
                }
            ))

            if loginItemManager.autoStartState == .requiresSystemApproval {
                Button("前往系统「登录项」批准后台权限...") {
                    loginItemManager.openSystemLoginItemsSettings()
                }
            }

            Toggle("启动时隐藏主窗口（仅留菜单栏）", isOn: $loginItemManager.startSilentlyInMenuBar)
            Toggle("关闭窗口后自动隐藏程序坞图标", isOn: $loginItemManager.hideDockWhenWindowClosed)

            Divider()

            Button(viewModel.trashWatcher.isMonitoring ? "暂停废纸篓实时监听" : "恢复废纸篓实时监听") {
                if viewModel.trashWatcher.isMonitoring {
                    viewModel.trashWatcher.stopMonitoring()
                } else {
                    viewModel.trashWatcher.startMonitoring()
                }
            }

            Button("立即检查废纸篓内现有应用残留") {
                openWindow(id: "main-window")
                AppDelegate.shared?.showMainConsoleWindow()
                viewModel.selectedSection = .trashMonitor
                Task {
                    _ = await viewModel.trashWatcher.scanExistingAppsInTrashNow()
                }
            }

            Divider()

            Button("打开主控制台窗口") {
                openWindow(id: "main-window")
                AppDelegate.shared?.showMainConsoleWindow()
            }
            .keyboardShortcut("o")

            Button("完全退出 MacAppCleaner") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
