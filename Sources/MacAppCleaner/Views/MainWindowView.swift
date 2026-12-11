import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var loginItemManager: LoginItemManager
    @ObservedObject private var preferences: AppPreferencesStore
    @Environment(\.openWindow) private var openWindow

    init(viewModel: AppViewModel, loginItemManager: LoginItemManager) {
        self.viewModel = viewModel
        self.loginItemManager = loginItemManager
        self.preferences = viewModel.preferences
    }

    private var cleanupHubs: [SidebarNavHub] {
        if preferences.isDeveloperMode {
            return [.smartCare, .appManagement, .junkAndRemnants, .spaceAnalysis, .developerCaches]
        }
        return [.smartCare, .appManagement, .junkAndRemnants, .spaceAnalysis]
    }

    private let systemHubs: [SidebarNavHub] = [
        .systemToolbox, .guardianCenter
    ]

    var body: some View {
        HStack(spacing: 0) {
            // 左侧自定义固定宽度导航栏（彻底告别 NavigationSplitView 标题跨栏溢出与分割线错位）
            VStack(spacing: 0) {
                // 左上角 84pt 顶栏（支持单击拖拽窗口、双击自动最大化/还原，同时避让左上角红黄绿交通灯按钮）
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 11) {
                        BrandAppIconMark(size: 34)
                            .shadow(color: AppTheme.brand.opacity(0.22), radius: 4, y: 2)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("MacAppCleaner")
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("专有深度清理引擎")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AppTheme.textTertiary)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 33)

                    Spacer(minLength: 0)
                }
                .frame(height: AppTheme.topBarHeight)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(AppTheme.dividerLine)
                        .frame(height: 1)
                }

                // 中部渐进式聚合主导航（隔离悬停状态到独立子视图，零主窗口重绘、零 Color.clear 暗闪、零行间死区）
                SidebarNavigationColumn(
                    cleanupHubs: cleanupHubs,
                    systemHubs: systemHubs,
                    selectedSection: viewModel.selectedSection,
                    isDeveloperMode: preferences.isDeveloperMode
                ) { chosen in
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        viewModel.selectedSection = chosen
                    }
                }

                Spacer(minLength: 8)

                // 底部圆角容量、模式切换与安全运行状态舱
                SidebarBottomStatusPod(
                    diskMonitor: viewModel.diskMonitor,
                    watcher: viewModel.trashWatcher,
                    loginItemManager: loginItemManager,
                    preferences: preferences,
                    onTapDisk: {
                        viewModel.selectedSection = .trashMonitor
                    },
                    onTapSafety: {
                        viewModel.selectedSection = .safetyAudit
                    },
                    onSwitchMode: { mode in
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                            viewModel.setExperienceMode(mode)
                        }
                    }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
            .frame(width: 244)
            .background(.ultraThinMaterial)
            .background(AppTheme.sidebarBackground.opacity(0.72))

            // 垂直像素分割线
            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(width: 1)

            // 右侧主工作区画布
            VStack(spacing: 0) {
                // 主页面内容（每个页面的 PageHeroHeader 高度同为 84pt，与左侧栏顶部分割线完美处于同一水平线！）
                Group {
                    switch viewModel.selectedSection {
                    case .smartCare:
                        SmartCareView(viewModel: viewModel)
                    case .uninstaller:
                        AppUninstallerView(viewModel: viewModel)
                    case .universalThinning:
                        UniversalThinningView(viewModel: viewModel)
                    case .systemJunk:
                        SystemJunkCleanerView(viewModel: viewModel)
                    case .spaceLens:
                        SpaceLensView(viewModel: viewModel)
                    case .largeAndDuplicates:
                        LargeAndDuplicateView(viewModel: viewModel)
                    case .developerCaches:
                        DevCacheCleanerView(viewModel: viewModel)
                    case .orphans:
                        OrphanCleanerView(viewModel: viewModel)
                    case .systemToolbox:
                        SystemToolboxView(viewModel: viewModel)
                    case .daemonsAndReceipts:
                        DaemonAndReceiptView(viewModel: viewModel)
                    case .trashMonitor:
                        TrashWatcherView(viewModel: viewModel, loginItemManager: loginItemManager)
                    case .safetyAudit:
                        SafetyAuditView(viewModel: viewModel)
                    case .history:
                        CleanupHistoryView(viewModel: viewModel)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                UpdateStatusInlineBanner(updater: AppUpdateChecker.shared)

                if !viewModel.hasFullDiskAccess {
                    FullDiskAccessBanner(
                        restrictedSandboxCount: viewModel.restrictedSandboxContainerCount,
                        onOpenSettings: {
                            PermissionManager.openFullDiskAccessSettings()
                        },
                        onRevealApp: {
                            PermissionManager.revealCurrentApplicationInFinder()
                        },
                        onRecheck: {
                            viewModel.refreshPermissionState(forceSandboxRecount: true)
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.canvasBackground)
            .overlay(alignment: .bottomTrailing) {
                // 悬浮卡片 Toast：绝不挤占主内容区高度或推动底部 StickyActionFooter 发生垂直位移
                if let banner = viewModel.statusBanner {
                    CleanupStatusToast(
                        banner: banner,
                        onUndo: { recordID in
                            viewModel.statusBanner = nil
                            Task { await viewModel.undoCleanupFromToast(recordID: recordID) }
                        },
                        onOpenHistory: {
                            viewModel.selectedSection = .history
                            viewModel.statusBanner = nil
                        },
                        onDismiss: {
                            viewModel.statusBanner = nil
                        }
                    )
                    .padding(.trailing, 20)
                    .padding(.bottom, viewModel.hasFullDiskAccess ? 74 : 122)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: viewModel.statusBanner?.id)
        }
        .overlay {
            if viewModel.isDropTargetHighlighted {
                AppDropTargetOverlayView()
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $viewModel.isDropTargetHighlighted) { providers in
            viewModel.handleDroppedProviders(providers)
        }
        .sheet(item: Binding(
            get: { viewModel.trashWatcher.activeAlertEvent },
            set: { viewModel.trashWatcher.activeAlertEvent = $0 }
        )) { event in
            TrashAlertSheetView(viewModel: viewModel, initialEvent: event)
        }
        .onReceive(NotificationCenter.default.publisher(for: .requestOpenMainWindow)) { _ in
            openWindow(id: "main-window")
            AppDelegate.shared?.showMainConsoleWindow()
        }
    }
}

private struct AppDropTargetOverlayView: View {
    var body: some View {
        ZStack {
            AppTheme.brand.opacity(0.11)
                .ignoresSafeArea()

            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    AppTheme.brand,
                    style: StrokeStyle(lineWidth: 2.5, dash: [9, 6])
                )
                .padding(16)

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(AppTheme.brand.opacity(0.14))
                        .frame(width: 68, height: 68)
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(AppTheme.brand)
                }

                Text("松开鼠标 · 立即连根分析该应用残留")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)

                Text("支持 /Applications、下载或桌面的第三方 .app · 自动拦截系统核心组件 · 100% 废纸篓可逆保护")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 28)
            .background(AppTheme.cardSurface.opacity(0.96))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: AppTheme.brand.opacity(0.22), radius: 18, y: 6)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(AppTheme.brand.opacity(0.32), lineWidth: 1)
            }
        }
    }
}

/// 将 13 个底层功能模块收敛为 7 个高辨识度一级侧边栏入口，降低小白认知负担且 680pt 高度一屏看全
private enum SidebarNavHub: String, Identifiable {
    case smartCare = "一键安全体检"
    case appManagement = "应用管理"
    case junkAndRemnants = "垃圾与残留"
    case spaceAnalysis = "空间透视与去重"
    case developerCaches = "开发者专清"
    case systemToolbox = "实用急救箱"
    case guardianCenter = "守护与安全中心"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .smartCare: return "bolt.heart.fill"
        case .appManagement: return "square.grid.2x2.fill"
        case .junkAndRemnants: return "wand.and.stars"
        case .spaceAnalysis: return "chart.pie.fill"
        case .developerCaches: return "wrench.and.screwdriver.fill"
        case .systemToolbox: return "cross.case.fill"
        case .guardianCenter: return "checkmark.shield.fill"
        }
    }

    func subtitle(isDeveloperMode: Bool) -> String {
        switch self {
        case .smartCare: return "纯安全缓存一键总览"
        case .appManagement: return isDeveloperMode ? "连根卸载 · 架构瘦身" : "连根卸载 · 一键重置"
        case .junkAndRemnants: return isDeveloperMode ? "日常垃圾 · 孤儿 · 服务" : "日常垃圾 · 孤儿残留"
        case .spaceAnalysis: return "占比雷达 · 大文件去重"
        case .developerCaches: return "包缓存 · 工程 · AI 模型"
        case .systemToolbox: return "本地快照 · 系统急救"
        case .guardianCenter: return "菜单栏 · 白名单 · 日志"
        }
    }

    func children(isDeveloperMode: Bool) -> [SidebarSection] {
        let all: [SidebarSection]
        switch self {
        case .smartCare: all = [.smartCare]
        case .appManagement: all = [.uninstaller, .universalThinning]
        case .junkAndRemnants: all = [.systemJunk, .orphans, .daemonsAndReceipts]
        case .spaceAnalysis: all = [.spaceLens, .largeAndDuplicates]
        case .developerCaches: all = [.developerCaches]
        case .systemToolbox: all = [.systemToolbox]
        case .guardianCenter: all = [.trashMonitor, .safetyAudit, .history]
        }
        guard !isDeveloperMode else { return all }
        return all.filter { !AppPreferencesStore.isDeveloperOnlySection($0) }
    }

    func primarySection(isDeveloperMode: Bool) -> SidebarSection {
        children(isDeveloperMode: isDeveloperMode).first ?? .smartCare
    }

    func contains(_ section: SidebarSection, isDeveloperMode: Bool) -> Bool {
        children(isDeveloperMode: isDeveloperMode).contains(section)
    }

    static func shortLabel(for section: SidebarSection) -> String {
        switch section {
        case .uninstaller: return "应用连根卸载"
        case .universalThinning: return "应用架构瘦身"
        case .systemJunk: return "日常垃圾清理"
        case .orphans: return "孤儿残留清理"
        case .daemonsAndReceipts: return "后台服务与收据"
        case .spaceLens: return "磁盘空间透视"
        case .largeAndDuplicates: return "大文件与重复去重"
        case .trashMonitor: return "菜单栏与废纸篓"
        case .safetyAudit: return "安全边界与白名单"
        case .history: return "清理审计日志"
        default: return section.rawValue
        }
    }
}

/// 侧边栏单点原子悬停协调器：确保鼠标在组间与组内快速滑过时永不出现双高亮、闪烁或滞留
private final class SidebarHoverCoordinator: ObservableObject {
    enum Target: Equatable {
        case hub(SidebarNavHub)
        case child(SidebarSection)
    }

    @Published var current: Target? = nil
    @Published var collapsedActiveHub: SidebarNavHub? = nil

    func setHovered(_ target: Target, isInside: Bool) {
        if isInside {
            if current != target {
                current = target
            }
        } else if current == target {
            current = nil
        }
    }

    func clearAll() {
        if current != nil {
            current = nil
        }
    }
}

/// 独立侧边栏导航列容器：将悬停状态完全隔离在侧边栏内部，绝不触发右侧主内容区重绘
private struct SidebarNavigationColumn: View {
    let cleanupHubs: [SidebarNavHub]
    let systemHubs: [SidebarNavHub]
    let selectedSection: SidebarSection
    let isDeveloperMode: Bool
    let onSelect: (SidebarSection) -> Void
    @StateObject private var hoverCoordinator = SidebarHoverCoordinator()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SidebarHubGroupBlock(
                    groupTitle: "空间深度清理",
                    hubs: cleanupHubs,
                    selectedSection: selectedSection,
                    isDeveloperMode: isDeveloperMode,
                    hoverCoordinator: hoverCoordinator,
                    onSelect: onSelect
                )

                SidebarHubGroupBlock(
                    groupTitle: "系统急救与守护",
                    hubs: systemHubs,
                    selectedSection: selectedSection,
                    isDeveloperMode: isDeveloperMode,
                    hoverCoordinator: hoverCoordinator,
                    onSelect: onSelect
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        .onChange(of: selectedSection) { _, newSection in
            if let collapsed = hoverCoordinator.collapsedActiveHub, !collapsed.contains(newSection, isDeveloperMode: isDeveloperMode) {
                hoverCoordinator.collapsedActiveHub = nil
            }
        }
        .onHover { inside in
            if !inside {
                hoverCoordinator.clearAll()
            }
        }
    }
}

private struct SidebarHubGroupBlock: View {
    let groupTitle: String
    let hubs: [SidebarNavHub]
    let selectedSection: SidebarSection
    let isDeveloperMode: Bool
    @ObservedObject var hoverCoordinator: SidebarHoverCoordinator
    let onSelect: (SidebarSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(groupTitle)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .padding(.horizontal, 10)
                .padding(.bottom, 5)

            ForEach(hubs) { hub in
                let visibleChildren = hub.children(isDeveloperMode: isDeveloperMode)
                let isHubActive = visibleChildren.contains(selectedSection)
                let hasSubPages = visibleChildren.count > 1
                let isExpanded = isHubActive && hasSubPages && (hoverCoordinator.collapsedActiveHub != hub)
                let isHubHovered = (hoverCoordinator.current == .hub(hub))
                let showLeafSelected = isHubActive && (!hasSubPages || !isExpanded)
                let showHubHover = isHubHovered && !showLeafSelected && !isExpanded

                VStack(alignment: .leading, spacing: 0) {
                    // 顶部主分组行（外层零死区 spacing: 0，点击已激活多子项父级仅折叠/展开，绝不意外跳页）
                    Button {
                        if !isHubActive {
                            hoverCoordinator.collapsedActiveHub = nil
                            onSelect(hub.primarySection(isDeveloperMode: isDeveloperMode))
                        } else if hasSubPages {
                            withAnimation(.easeOut(duration: 0.16)) {
                                hoverCoordinator.collapsedActiveHub = (hoverCoordinator.collapsedActiveHub == hub) ? nil : hub
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: hub.icon)
                                .font(.system(size: 13.5, weight: isHubActive ? .semibold : .medium))
                                .foregroundStyle(
                                    isHubActive
                                        ? AppTheme.brand
                                        : (isHubHovered ? AppTheme.textPrimary : AppTheme.textSecondary)
                                )
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(hub.rawValue)
                                    .font(.system(size: 13, weight: isHubActive ? .semibold : .medium))
                                    .foregroundStyle(isHubActive ? AppTheme.brand : AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(hub.subtitle(isDeveloperMode: isDeveloperMode))
                                    .font(.system(size: 11))
                                    .foregroundStyle(
                                        isHubActive
                                            ? AppTheme.brand.opacity(0.76)
                                            : (isHubHovered ? AppTheme.textSecondary : AppTheme.textTertiary)
                                    )
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            if hasSubPages {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(
                                        isHubActive
                                            ? AppTheme.brand.opacity(0.85)
                                            : (isHubHovered ? AppTheme.textSecondary : AppTheme.textTertiary.opacity(0.65))
                                    )
                                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            // 严禁使用 Color.clear 做插值（rgba(0,0,0,0) 过渡会产生暗灰闪烁），改为同色双层纯 opacity
                            ZStack {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(AppTheme.subtleFill)
                                    .opacity(showHubHover ? 0.85 : 0.0)
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(AppTheme.selectedCardSurface)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(AppTheme.brand.opacity(0.18), lineWidth: 1)
                                    }
                                    .opacity(showLeafSelected ? 1.0 : 0.0)
                            }
                        }
                        .padding(.vertical, 1.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        hoverCoordinator.setHovered(.hub(hub), isInside: inside)
                    }

                    // 组内子项：带左侧树状引导轨，同色纯 opacity 悬停，零闪烁
                    if isExpanded {
                        HStack(spacing: 0) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(AppTheme.brand.opacity(0.22))
                                .frame(width: 1.5)
                                .padding(.leading, 19)
                                .padding(.vertical, 5)

                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(visibleChildren) { child in
                                    let isChildSelected = (selectedSection == child)
                                    let isChildHovered = (hoverCoordinator.current == .child(child))
                                    let showChildHover = isChildHovered && !isChildSelected

                                    Button {
                                        onSelect(child)
                                    } label: {
                                        HStack(spacing: 7) {
                                            Circle()
                                                .fill(
                                                    isChildSelected
                                                        ? AppTheme.brand
                                                        : (isChildHovered ? AppTheme.brand.opacity(0.55) : AppTheme.textTertiary.opacity(0.40))
                                                )
                                                .frame(width: isChildSelected ? 5.5 : 4.5, height: isChildSelected ? 5.5 : 4.5)

                                            Text(SidebarNavHub.shortLabel(for: child))
                                                .font(.system(size: 12, weight: isChildSelected ? .semibold : .medium))
                                                .foregroundStyle(
                                                    isChildSelected
                                                        ? AppTheme.brand
                                                        : (isChildHovered ? AppTheme.textPrimary : AppTheme.textSecondary)
                                                )
                                                .lineLimit(1)

                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5.5)
                                        .background {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(AppTheme.subtleFill)
                                                    .opacity(showChildHover ? 0.85 : 0.0)
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .fill(AppTheme.selectedCardSurface)
                                                    .opacity(isChildSelected ? 1.0 : 0.0)
                                            }
                                        }
                                        .padding(.vertical, 1)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .onHover { inside in
                                        hoverCoordinator.setHovered(.child(child), isInside: inside)
                                    }
                                }
                            }
                            .padding(.leading, 8)
                            .padding(.trailing, 5)
                        }
                        .padding(.bottom, 5)
                        .transition(.opacity)
                    }
                }
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.cardSurface)
                        .opacity(isExpanded ? 0.72 : 0.0)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
                                .opacity(isExpanded ? 1.0 : 0.0)
                        }
                }
                .padding(.vertical, isExpanded ? 1.5 : 0)
            }
        }
    }
}

private struct FullDiskAccessBanner: View {
    let restrictedSandboxCount: Int
    let onOpenSettings: () -> Void
    let onRevealApp: () -> Void
    let onRecheck: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppTheme.ochre)

            Text(restrictedSandboxCount > 0
                 ? "检测到 \(restrictedSandboxCount) 个沙盒容器（~/Library/Containers）处于权限盲区，开启完全磁盘访问可深度清扫"
                 : "开启「完全磁盘访问权限」可完整扫描 ~/Library/Containers 沙盒容器残留")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(0)

            Button("定位本应用", action: onRevealApp)
                .buttonStyle(SubtleSecondaryButtonStyle())

            Button("打开系统设置授权", action: onOpenSettings)
                .buttonStyle(BrandPrimaryButtonStyle())
                .fixedSize(horizontal: true, vertical: false)

            Button(action: onRecheck) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("重新检测权限状态")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(AppTheme.ochre.opacity(0.08))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppTheme.ochre.opacity(0.20))
                .frame(height: 1)
        }
    }
}

private final class ToastAutoDismissController: ObservableObject {
    @Published var isHovering: Bool = false
    private var timer: Timer?
    private var elapsedSeconds: TimeInterval = 0
    private var durationSeconds: TimeInterval = 6.0
    private var activeBannerID: UUID?
    private var dismissHandler: (() -> Void)?

    func arm(bannerID: UUID, isWarning: Bool, hasUndo: Bool, onDismiss: @escaping () -> Void) {
        if activeBannerID == bannerID, timer != nil {
            dismissHandler = onDismiss
            return
        }
        invalidate()
        activeBannerID = bannerID
        elapsedSeconds = 0
        durationSeconds = isWarning ? 10.0 : (hasUndo ? 8.0 : 6.0)
        dismissHandler = onDismiss

        let newTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.isHovering { return }
            self.elapsedSeconds += 0.25
            if self.elapsedSeconds >= self.durationSeconds {
                let handler = self.dismissHandler
                self.invalidate()
                handler?()
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
        dismissHandler = nil
    }

    deinit {
        timer?.invalidate()
    }
}

private struct CleanupStatusToast: View {
    let banner: StatusBanner
    var onUndo: ((UUID) -> Void)? = nil
    let onOpenHistory: () -> Void
    let onDismiss: () -> Void
    @StateObject private var autoDismiss = ToastAutoDismissController()

    var body: some View {
        let toneColor = banner.isWarning ? AppTheme.ochre : AppTheme.sage
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: banner.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(toneColor)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(banner.title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)

                Text(banner.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    if let undoRecordID = banner.undoRecordID, let onUndo {
                        Button {
                            autoDismiss.invalidate()
                            onUndo(undoRecordID)
                        } label: {
                            Label("一键撤销", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }

                    Button("打开废纸篓") {
                        PermissionManager.openTrashInFinder()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Button("审计日志") {
                        autoDismiss.invalidate()
                        onOpenHistory()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                }
                .padding(.top, 3)
            }

            Spacer(minLength: 4)

            Button {
                autoDismiss.invalidate()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("关闭通知（鼠标悬停可暂停自动消失）")
            .accessibilityLabel("关闭通知")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 460)
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(toneColor.opacity(0.35), lineWidth: 1.2)
        }
        .onHover { inside in
            autoDismiss.isHovering = inside
        }
        .onAppear {
            autoDismiss.arm(
                bannerID: banner.id,
                isWarning: banner.isWarning,
                hasUndo: banner.undoRecordID != nil,
                onDismiss: onDismiss
            )
        }
        .onChange(of: banner.id) { _, newID in
            autoDismiss.arm(
                bannerID: newID,
                isWarning: banner.isWarning,
                hasUndo: banner.undoRecordID != nil,
                onDismiss: onDismiss
            )
        }
        .onDisappear {
            autoDismiss.invalidate()
        }
    }
}

private struct SidebarBottomStatusPod: View {
    @ObservedObject var diskMonitor: DiskSpaceMonitor
    @ObservedObject var watcher: TrashWatcher
    @ObservedObject var loginItemManager: LoginItemManager
    @ObservedObject var preferences: AppPreferencesStore
    @ObservedObject private var updateChecker = AppUpdateChecker.shared
    let onTapDisk: () -> Void
    let onTapSafety: () -> Void
    let onSwitchMode: (WorkspaceExperienceMode) -> Void

    var body: some View {
        let snap = diskMonitor.snapshot
        let health = diskMonitor.currentHealthLevel
        let barTint: Color = {
            switch health {
            case .healthy:  return AppTheme.brand
            case .caution:  return AppTheme.ochre
            case .critical: return AppTheme.danger
            }
        }()

        VStack(alignment: .leading, spacing: 8) {
            // 渐进式披露模式切换：标准模式 vs 极客与开发模式
            HStack(spacing: 4) {
                ForEach(WorkspaceExperienceMode.allCases) { mode in
                    let isSelected = (preferences.experienceMode == mode)
                    Button {
                        onSwitchMode(mode)
                    } label: {
                        Text(mode.shortLabel + "模式")
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .foregroundStyle(isSelected ? AppTheme.brand : AppTheme.textSecondary)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(AppTheme.cardSurface)
                                        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(AppTheme.brand.opacity(0.22), lineWidth: 1)
                                        }
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(mode.descriptionText)
                }
            }
            .padding(2.5)
            .background(AppTheme.subtleFill)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(height: 1)

            Button(action: onTapDisk) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: health == .critical ? "externaldrive.fill.badge.exclamationmark" : "internaldrive.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(barTint)
                        Text(snap.volumeName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("剩 \(snap.compactAvailableText)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(barTint)
                    }

                    ProportionalVolumeBar(
                        value: snap.usedBytes,
                        maxTotal: max(1, snap.totalBytes),
                        tint: barTint
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击配置菜单栏磁盘仪表盘与低空间预警")

            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(height: 1)

            Button(action: onTapSafety) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.sage)
                    Text("双向白名单防线已开启")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(watcher.isMonitoring ? AppTheme.sage : AppTheme.ochre)
                        .frame(width: 6, height: 6)
                    Text(watcher.isMonitoring ? "废纸篓守护中" : "监听已暂停")
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    Circle()
                        .fill(loginItemManager.autoStartState == .enabled ? AppTheme.sage : AppTheme.textTertiary.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(loginItemManager.autoStartState == .enabled ? "开机自启" : "未自启")
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                .help(loginItemManager.autoStartState.statusText)
            }

            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(height: 1)

            HStack(spacing: 5) {
                Image(systemName: updateChecker.signingStatus.isPersistent ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(updateChecker.signingStatus.isPersistent ? AppTheme.sage : AppTheme.ochre)
                    .help(updateChecker.signingStatus.tooltip)

                Text(updateChecker.updateStageText ?? updateChecker.formattedVersionLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(
                        updateChecker.isReadyToRestart
                            ? AppTheme.sage
                            : (updateChecker.isUpdating ? AppTheme.brand : AppTheme.textTertiary)
                    )
                    .lineLimit(1)
                    .help(updateChecker.signingStatus.tooltip)

                Spacer(minLength: 4)

                switch updateChecker.status {
                case .readyToRestart(let release):
                    Button {
                        updateChecker.applyStagedUpdateAndRestart()
                    } label: {
                        Text("立即重启 v\(release.version)")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .foregroundStyle(.white)
                            .background(AppTheme.sage)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("新版本 v\(release.version) 已在后台下载并验签就绪，点击 1 秒完成重启更新")
                case .available(let release):
                    Button {
                        updateChecker.applyStagedUpdateOrDownload(release)
                    } label: {
                        Text("更新 v\(release.version)")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .foregroundStyle(.white)
                            .background(AppTheme.brand)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("发现新版本 v\(release.version)，点击下载并校验")
                case .downloading(_, let progress, _):
                    Text("下载 \(Int((progress * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.brand)
                case .verifying:
                    HStack(spacing: 3.5) {
                        ProgressView().controlSize(.mini)
                        Text("校验中")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.brand)
                case .installing:
                    HStack(spacing: 3.5) {
                        ProgressView().controlSize(.mini)
                        Text("重启中")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(AppTheme.brand)
                case .upToDate:
                    Text("已是最新")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.sage)
                case .failed(_, let release):
                    Button {
                        if let release {
                            updateChecker.downloadAndStage(release, silent: false)
                        } else {
                            updateChecker.checkForUpdatesManually()
                        }
                    } label: {
                        Text("失败重试")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.ochre)
                    }
                    .buttonStyle(.plain)
                case .idle, .checking:
                    Button {
                        updateChecker.checkForUpdatesManually()
                    } label: {
                        HStack(spacing: 3.5) {
                            if updateChecker.isChecking {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            Text(updateChecker.isChecking ? "检查中…" : "检查更新")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.brand)
                    }
                    .buttonStyle(.plain)
                    .disabled(updateChecker.isChecking)
                    .help("手动向 GitHub Releases 检查最新版本")
                }
            }

            if updateChecker.isUpdating || updateChecker.isPreDownloading {
                ProgressView(value: updateChecker.downloadProgress)
                    .progressViewStyle(.linear)
                    .tint(AppTheme.brand)
            }
        }
        .padding(12)
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
        }
    }
}
