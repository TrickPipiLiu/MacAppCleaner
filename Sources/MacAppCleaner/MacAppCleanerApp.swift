import SwiftUI
import AppKit

extension Notification.Name {
    static let requestOpenMainWindow = Notification.Name("MacAppCleaner.RequestOpenMainWindow")
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    static weak var shared: AppDelegate?
    private weak var cachedMainWindow: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.shared = self
        if LoginItemManager.shared.startSilentlyInMenuBar {
            NSApplication.shared.setActivationPolicy(.accessory)
        } else {
            NSApplication.shared.setActivationPolicy(.regular)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )

        // 统一配置无冗余系统标题文字的沉浸式窗口（保留左上角红黄绿控制按钮，杜绝标题文字溢出到左侧菜单栏）
        DispatchQueue.main.async { [weak self] in
            for win in NSApplication.shared.windows where Self.isMainConsoleWindow(win) {
                Self.configureCleanWindowChrome(win)
                if LoginItemManager.shared.startSilentlyInMenuBar {
                    self?.cachedMainWindow = win
                    win.orderOut(nil)
                }
            }
            if !LoginItemManager.shared.startSilentlyInMenuBar {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainConsoleWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func handleWindowWillClose(_ notification: Notification) {
        guard let closingWin = notification.object as? NSWindow,
              Self.isMainConsoleWindow(closingWin) else { return }
        cachedMainWindow = closingWin

        guard LoginItemManager.shared.hideDockWhenWindowClosed else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let anyVisibleMain = NSApplication.shared.windows.contains {
                $0.isVisible && Self.isMainConsoleWindow($0)
            }
            if !anyVisibleMain {
                NSApplication.shared.setActivationPolicy(.accessory)
            }
        }
    }

    func showMainConsoleWindow() {
        NSApplication.shared.setActivationPolicy(.regular)
        if let win = NSApplication.shared.windows.first(where: { Self.isMainConsoleWindow($0) }) ?? cachedMainWindow {
            Self.configureCleanWindowChrome(win)
            win.makeKeyAndOrderFront(nil)
        } else {
            NotificationCenter.default.post(name: .requestOpenMainWindow, object: nil)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    static func configureCleanWindowChrome(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.toolbar = nil
    }

    private static func isMainConsoleWindow(_ window: NSWindow) -> Bool {
        let className = String(describing: type(of: window))
        if className.contains("StatusBar") || className.contains("MenuBar") || className.contains("Popup") {
            return false
        }
        return window.canBecomeMain || window.styleMask.contains(.titled)
    }
}

struct MacAppCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()
    @StateObject private var loginItemManager = LoginItemManager.shared

    var body: some Scene {
        Window("MacAppCleaner", id: "main-window") {
            MainWindowView(viewModel: viewModel, loginItemManager: loginItemManager)
                .ignoresSafeArea(.container, edges: .top)
                .frame(minWidth: 1080, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)

        MenuBarExtra("MacAppCleaner", systemImage: viewModel.trashWatcher.isMonitoring ? "sparkles.tv.fill" : "trash.slash") {
            MenuBarContentView(viewModel: viewModel, loginItemManager: loginItemManager)
        }
    }
}

@main
enum MainEntry {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            SelfTestRunner.runAndExit()
        }
        MacAppCleanerApp.main()
    }
}
