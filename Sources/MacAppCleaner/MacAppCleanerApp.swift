import SwiftUI
import AppKit

extension Notification.Name {
    static let requestOpenMainWindow = Notification.Name("MacAppCleaner.RequestOpenMainWindow")
    static let requestFocusSearchField = Notification.Name("MacAppCleaner.RequestFocusSearchField")
}

/// 窗口顶栏命中判定与双击缩放几何计算引擎（纯函数可单测，彻底绕过 NSTitlebarView / SwiftUI AppKitWindowController 拦截）
enum WindowChromeInteractionLogic {

    struct ZoomFrameDecision {
        let targetFrame: NSRect
        let updatedSavedRestoreFrame: NSRect?
        let isExpandingToVisibleFrame: Bool
    }

    /// 判定窗口内坐标点是否落在可拖拽 / 可双击缩放的 84pt 沉浸式顶栏空白与标题区
    /// - 注意：保留四周 5pt 原生窗口边缘缩放手柄区，并避让左上角红黄绿控制按钮
    static func shouldInterceptTopBarPoint(
        windowPoint: NSPoint,
        windowSize: NSSize,
        topBarHeight: CGFloat,
        trafficLightRects: [NSRect]
    ) -> Bool {
        let edgeResizeMargin: CGFloat = 5.0
        guard windowPoint.x >= edgeResizeMargin,
              windowPoint.x <= windowSize.width - edgeResizeMargin else {
            return false
        }

        let topOffset = windowSize.height - windowPoint.y
        guard topOffset >= edgeResizeMargin, topOffset <= topBarHeight else {
            return false
        }

        for rect in trafficLightRects where rect.contains(windowPoint) {
            return false
        }
        return true
    }

    /// 计算双击顶栏后的目标窗口 Frame（未铺满桌面时平滑放大至 visibleFrame，已铺满时平滑还原至放大前尺寸）
    static func computeNextZoomFrame(
        currentFrame: NSRect,
        visibleFrame: NSRect,
        savedRestoreFrame: NSRect?
    ) -> ZoomFrameDecision {
        let tolerance: CGFloat = 8.0
        let isCurrentlyMaximized =
            abs(currentFrame.origin.x - visibleFrame.origin.x) <= tolerance &&
            abs(currentFrame.origin.y - visibleFrame.origin.y) <= tolerance &&
            abs(currentFrame.width - visibleFrame.width) <= tolerance &&
            abs(currentFrame.height - visibleFrame.height) <= tolerance

        if isCurrentlyMaximized {
            let fallbackW = min(1240.0, round(visibleFrame.width * 0.85))
            let fallbackH = min(800.0, round(visibleFrame.height * 0.85))
            let fallbackFrame = NSRect(
                x: round(visibleFrame.midX - fallbackW / 2.0),
                y: round(visibleFrame.midY - fallbackH / 2.0),
                width: fallbackW,
                height: fallbackH
            )

            let candidateRestore = savedRestoreFrame ?? fallbackFrame
            // 防止异常情况下保存的恢复尺寸本身也等于最大化尺寸导致双击无变化
            let restoreMatchesVisible =
                abs(candidateRestore.width - visibleFrame.width) <= tolerance &&
                abs(candidateRestore.height - visibleFrame.height) <= tolerance
            let target = restoreMatchesVisible ? fallbackFrame : candidateRestore

            return ZoomFrameDecision(
                targetFrame: target,
                updatedSavedRestoreFrame: nil,
                isExpandingToVisibleFrame: false
            )
        } else {
            return ZoomFrameDecision(
                targetFrame: visibleFrame,
                updatedSavedRestoreFrame: currentFrame,
                isExpandingToVisibleFrame: true
            )
        }
    }
}

/// 冷启动 Dock 拖放 URL 暂存队列（解决通过拖放 .app 到 Dock 冷启动应用时 AppViewModel.shared 尚未初始化导致事件丢失的问题）
final class PendingDropURLQueue: @unchecked Sendable {
    static let shared = PendingDropURLQueue()

    private let lock = NSLock()
    private var pendingURLs: [URL] = []

    func enqueue(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        lock.lock()
        pendingURLs.append(contentsOf: urls)
        lock.unlock()
    }

    func drain() -> [URL] {
        lock.lock()
        let items = pendingURLs
        pendingURLs.removeAll()
        lock.unlock()
        return items
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    static weak var shared: AppDelegate?
    private weak var cachedMainWindow: NSWindow?

    private var localMouseMonitor: Any?
    private var configuredChromeWindowIDs: Set<ObjectIdentifier> = []
    private var savedPreZoomFrames: [ObjectIdentifier: NSRect] = [:]
    private weak var dragCandidateWindow: NSWindow?
    private var dragStartScreenPoint: NSPoint = .zero
    private var lastTopBarMouseDownUptime: TimeInterval = 0
    private var lastTopBarMouseDownScreenPoint: NSPoint = .zero
    private var lastZoomTriggerUptime: TimeInterval = 0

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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )

        installTitleBarMouseMonitorIfNeeded()
        AppUpdateChecker.shared.start()

        // 统一配置无冗余系统标题文字的沉浸式窗口（保留左上角红黄绿控制按钮，杜绝标题文字溢出到左侧菜单栏）
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for win in NSApplication.shared.windows where Self.isMainConsoleWindow(win) {
                self.configureCleanWindowChromeIfNeeded(win)
                if LoginItemManager.shared.startSilentlyInMenuBar {
                    self.cachedMainWindow = win
                    win.orderOut(nil)
                }
            }
            if !LoginItemManager.shared.startSilentlyInMenuBar {
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppUpdateChecker.shared.stop()
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        NotificationCenter.default.removeObserver(self)
        configuredChromeWindowIDs.removeAll()
        savedPreZoomFrames.removeAll()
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

    /// 支持将任意 .app 直接拖放到程序坞（Dock）上的 MacAppCleaner 图标触发连根卸载分析（冷启动时自动入队待主视图就绪后立即派发）
    func application(_ application: NSApplication, open urls: [URL]) {
        showMainConsoleWindow()
        if let vm = AppViewModel.shared {
            vm.handleDroppedURLs(urls)
        } else {
            PendingDropURLQueue.shared.enqueue(urls)
        }
    }

    // MARK: - 窗口级 NSEvent 事件监听器（先于 NSTitlebarContainerView 与 NSHostingView 接管 84pt 顶栏拖拽与双击缩放）

    private func installTitleBarMouseMonitorIfNeeded() {
        guard localMouseMonitor == nil else { return }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handleMonitoredMouseEvent(event)
        }
    }

    private func handleMonitoredMouseEvent(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseUp:
            if dragCandidateWindow != nil {
                dragCandidateWindow = nil
                return nil
            }
            return event

        case .leftMouseDragged:
            guard let win = dragCandidateWindow else {
                return event
            }
            let curScreen = NSEvent.mouseLocation
            let moved = hypot(curScreen.x - dragStartScreenPoint.x, curScreen.y - dragStartScreenPoint.y)
            guard moved >= 2.0 else {
                return nil
            }
            dragCandidateWindow = nil
            lastTopBarMouseDownUptime = 0
            win.performDrag(with: event)
            return nil

        case .leftMouseDown:
            guard let win = event.window,
                  Self.isMainConsoleWindow(win),
                  win.attachedSheet == nil,
                  !win.styleMask.contains(.fullScreen) else {
                dragCandidateWindow = nil
                return event
            }

            let loc = event.locationInWindow
            let trafficRects: [NSRect] = [
                NSWindow.ButtonType.closeButton,
                .miniaturizeButton,
                .zoomButton
            ].compactMap { buttonType in
                guard let btn = win.standardWindowButton(buttonType), !btn.isHidden else { return nil }
                return btn.convert(btn.bounds, to: nil).insetBy(dx: -4, dy: -4)
            }

            guard WindowChromeInteractionLogic.shouldInterceptTopBarPoint(
                windowPoint: loc,
                windowSize: win.frame.size,
                topBarHeight: AppTheme.topBarHeight,
                trafficLightRects: trafficRects
            ) else {
                dragCandidateWindow = nil
                return event
            }

            // 放行右侧 PageHeroHeader trailing() 工具区（搜索框、排序菜单、分段标签、刷新/扫描按钮）
            if TitleBarInteractiveRegistry.shared.contains(windowPoint: loc, in: win) {
                dragCandidateWindow = nil
                return event
            }

            // 放行任何原生 AppKit 控件或编辑器焦点视图
            if let hitView = win.contentView?.hitTest(loc),
               (hitView is NSControl || hitView is NSText) {
                dragCandidateWindow = nil
                return event
            }

            if !win.isKeyWindow {
                win.makeKeyAndOrderFront(nil)
            }

            let now = ProcessInfo.processInfo.systemUptime
            let screenPt = NSEvent.mouseLocation
            let doubleInterval = max(0.28, NSEvent.doubleClickInterval)
            let isRapidSecondClick =
                (lastTopBarMouseDownUptime > 0) &&
                (now - lastTopBarMouseDownUptime <= doubleInterval) &&
                (hypot(screenPt.x - lastTopBarMouseDownScreenPoint.x, screenPt.y - lastTopBarMouseDownScreenPoint.y) <= 7.0)

            if event.clickCount >= 2 || isRapidSecondClick {
                dragCandidateWindow = nil
                lastTopBarMouseDownUptime = 0
                if now - lastZoomTriggerUptime > 0.25 {
                    lastZoomTriggerUptime = now
                    performTitleBarDoubleClickAction(on: win)
                }
                return nil
            }

            dragCandidateWindow = win
            dragStartScreenPoint = screenPt
            lastTopBarMouseDownUptime = now
            lastTopBarMouseDownScreenPoint = screenPt
            return nil

        default:
            return event
        }
    }

    private func performTitleBarDoubleClickAction(on window: NSWindow) {
        let globalDomainPref = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
        let action = (globalDomainPref ?? UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize").lowercased()

        if action == "none" || action == "false" {
            return
        }
        if action == "minimize" {
            window.performMiniaturize(nil)
            return
        }

        guard let screen = window.screen ?? NSScreen.main else {
            window.zoom(nil)
            return
        }

        let key = ObjectIdentifier(window)
        let decision = WindowChromeInteractionLogic.computeNextZoomFrame(
            currentFrame: window.frame,
            visibleFrame: screen.visibleFrame,
            savedRestoreFrame: savedPreZoomFrames[key]
        )

        if let saved = decision.updatedSavedRestoreFrame {
            savedPreZoomFrames[key] = saved
        }
        window.setFrame(decision.targetFrame, display: true, animate: true)
    }

    @objc private func handleWindowDidBecomeKey(_ notification: Notification) {
        guard let win = notification.object as? NSWindow,
              Self.isMainConsoleWindow(win) else { return }
        configureCleanWindowChromeIfNeeded(win)
    }

    @objc private func handleWindowWillClose(_ notification: Notification) {
        guard let closingWin = notification.object as? NSWindow,
              Self.isMainConsoleWindow(closingWin) else { return }
        cachedMainWindow = closingWin
        let winID = ObjectIdentifier(closingWin)
        configuredChromeWindowIDs.remove(winID)
        savedPreZoomFrames.removeValue(forKey: winID)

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
            configureCleanWindowChromeIfNeeded(win)
            win.makeKeyAndOrderFront(nil)
        } else {
            NotificationCenter.default.post(name: .requestOpenMainWindow, object: nil)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func configureCleanWindowChromeIfNeeded(_ window: NSWindow) {
        let winID = ObjectIdentifier(window)
        guard !configuredChromeWindowIDs.contains(winID) else { return }
        configuredChromeWindowIDs.insert(winID)
        Self.configureCleanWindowChrome(window)
    }

    static func configureCleanWindowChrome(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.toolbar = nil
    }

    private static func isMainConsoleWindow(_ window: NSWindow) -> Bool {
        let className = String(describing: type(of: window))
        if className.contains("StatusBar") || className.contains("MenuBar") || className.contains("Popup") || className.contains("Popover") || className.contains("Panel") {
            return false
        }
        return window.canBecomeMain && window.styleMask.contains(.resizable)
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
        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…") {
                    AppDelegate.shared?.showMainConsoleWindow()
                    AppUpdateChecker.shared.checkForUpdatesManually()
                }
            }

            CommandMenu("扫描与操作") {
                Button("刷新 / 重新扫描当前模块") {
                    AppDelegate.shared?.showMainConsoleWindow()
                    viewModel.refreshCurrentSection()
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("聚焦当前页搜索框") {
                    AppDelegate.shared?.showMainConsoleWindow()
                    NotificationCenter.default.post(name: .requestFocusSearchField, object: nil)
                }
                .keyboardShortcut("f", modifiers: [.command])

                Button("选择外部应用 (.app) 连根卸载...") {
                    AppDelegate.shared?.showMainConsoleWindow()
                    viewModel.pickExternalAppBundleToUninstall()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Divider()

                Button("空间透视：返回上一级目录") {
                    viewModel.stepUpSpaceLensParent()
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(viewModel.selectedSection != .spaceLens || viewModel.spaceLensStore.breadcrumbIDs.count <= 1)
            }

            CommandMenu("模块导航") {
                Button("一键安全体检") { viewModel.selectedSection = .smartCare }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("应用连根卸载") { viewModel.selectedSection = .uninstaller }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("应用架构瘦身") { viewModel.selectedSection = .universalThinning }
                    .keyboardShortcut("3", modifiers: [.command])
                Button("日常垃圾清理") { viewModel.selectedSection = .systemJunk }
                    .keyboardShortcut("4", modifiers: [.command])
                Button("磁盘空间透视") { viewModel.selectedSection = .spaceLens }
                    .keyboardShortcut("5", modifiers: [.command])
                Button("大文件与重复去重") { viewModel.selectedSection = .largeAndDuplicates }
                    .keyboardShortcut("6", modifiers: [.command])
                Button("开发者缓存与项目瘦身") { viewModel.selectedSection = .developerCaches }
                    .keyboardShortcut("7", modifiers: [.command])
                Button("孤儿残留清理") { viewModel.selectedSection = .orphans }
                    .keyboardShortcut("8", modifiers: [.command])

                Divider()

                Button("实用急救工具箱") { viewModel.selectedSection = .systemToolbox }
                    .keyboardShortcut("t", modifiers: [.command])
                Button("安全边界与忽略白名单") { viewModel.selectedSection = .safetyAudit }
                    .keyboardShortcut("9", modifiers: [.command])
                Button("清理审计日志") { viewModel.selectedSection = .history }
                    .keyboardShortcut("0", modifiers: [.command])
            }
        }

        MenuBarExtra {
            MenuBarContentView(viewModel: viewModel, loginItemManager: loginItemManager)
        } label: {
            MenuBarStatusLabelView(
                watcher: viewModel.trashWatcher,
                diskMonitor: viewModel.diskMonitor,
                memoryMonitor: viewModel.memoryMonitor,
                cpuMonitor: viewModel.cpuMonitor
            )
        }
        .menuBarExtraStyle(.window)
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
