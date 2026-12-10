import SwiftUI
import AppKit

/// 应用卸载页专属局部键盘监听器（零 @State 宏，严格避让搜索框输入焦点与组合快捷键）
@MainActor
private final class AppUninstallerKeyMonitor: ObservableObject {
    private var monitor: Any?

    func attach(
        onMoveUp: @escaping () -> Void,
        onMoveDown: @escaping () -> Void,
        onQuickLook: @escaping () -> Bool
    ) {
        detach()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
                return event
            }
            if let keyWindow = NSApp.keyWindow {
                if keyWindow.attachedSheet != nil { return event }
                if keyWindow.firstResponder is NSTextView { return event }
            }

            switch event.keyCode {
            case 126: // ↑
                onMoveUp()
                return nil
            case 125: // ↓
                onMoveDown()
                return nil
            case 49: // Space
                return onQuickLook() ? nil : event
            default:
                return event
            }
        }
    }

    func detach() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

struct AppUninstallerView: View {
    @ObservedObject var viewModel: AppViewModel
    @StateObject private var keyMonitor = AppUninstallerKeyMonitor()

    private var selectedLeftoverBytes: Int64 {
        viewModel.currentAppLeftovers.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    private var selectedLeftoverCount: Int {
        viewModel.currentAppLeftovers.filter(\.isSelected).count
    }

    private var hasAdminItemsSelected: Bool {
        viewModel.currentAppLeftovers.contains { $0.isSelected && $0.requiresAdmin }
    }

    private var isResetOnlyMode: Bool {
        selectedLeftoverCount > 0 && !viewModel.currentAppLeftovers.contains { $0.isSelected && $0.category == .appBundle }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 统一 84pt 顶栏（与左侧边栏顶部分割线 100% 像素级水平贯通，支持拖拽与双击自动缩放）
            PageHeroHeader(
                icon: "square.grid.2x2.fill",
                iconTone: .accent,
                title: "应用连根卸载",
                subtitle: "按本体 + 关联残留总体积精准连根清理"
            ) {
                HStack(spacing: 8) {
                    ModernSearchField(
                        placeholder: "搜索应用或 Bundle ID...",
                        text: $viewModel.appSearchQuery,
                        width: 190
                    )

                    Menu {
                        ForEach(AppSortOrder.allCases) { order in
                            Button {
                                viewModel.appSortOrder = order
                            } label: {
                                if viewModel.appSortOrder == order {
                                    Label(order.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(order.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.brand)
                            Text(shortSortLabel(viewModel.appSortOrder))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)

                    Button {
                        viewModel.pickExternalAppBundleToUninstall()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.app")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("选择/拖入 .app")
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .help("也可直接将任意第三方 .app 拖入本窗口或 Dock 图标（快捷键 ⌘O）")

                    Button {
                        Task { await viewModel.loadInstalledApps() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("刷新")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(viewModel.isScanningApps)
                }
            }

            // 下方左右双栏无边框精排结构
            HStack(spacing: 0) {
                // 左分栏：已安装第三方应用卡片列表（直接读取 O(1) 预排序数组，零帧内重排）
                VStack(spacing: 0) {
                    AppSourceFilterBar(
                        selection: $viewModel.appSourceFilter,
                        externalCount: viewModel.externalAppsCount,
                        appStoreCount: viewModel.appStoreAppsCount
                    )

                    if viewModel.hasPendingAppOrderRefresh {
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                viewModel.applyPendingAppOrderRefresh()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.arrow.down.circle.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("已算完关联残留 · 点击按最新占用重排")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(AppTheme.brand)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppTheme.brand.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(AppTheme.brand.opacity(0.24), lineWidth: 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                    }

                    if viewModel.isScanningApps {
                        VStack(spacing: 14) {
                            ProgressView()
                                .controlSize(.large)
                            Text("正在多核并发扫描本机应用与开发者签名指纹...")
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if viewModel.displayedApps.isEmpty {
                        ContentUnavailableView(
                            "未找到匹配的应用",
                            systemImage: "app.dashed",
                            description: Text("请尝试清空搜索关键词，或点击右上角刷新重新扫描")
                        )
                    } else {
                        ScrollViewReader { scrollProxy in
                            ScrollView {
                                LazyVStack(spacing: 7) {
                                    ForEach(viewModel.displayedApps) { app in
                                        AppListRowCard(
                                            app: app,
                                            maxBytes: viewModel.displayedMaxAppBytes,
                                            isSelected: viewModel.selectedAppID == app.id,
                                            onSelect: {
                                                viewModel.selectApp(app)
                                            },
                                            onIgnore: {
                                                viewModel.ignoreInstalledApp(app)
                                            }
                                        )
                                        .id(app.id)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                            }
                            .onChange(of: viewModel.selectedAppID) { _, newID in
                                guard let newID else { return }
                                withAnimation(.easeOut(duration: 0.16)) {
                                    scrollProxy.scrollTo(newID, anchor: .center)
                                }
                            }
                        }
                    }

                    // 左下角体积汇总统计舱
                    HStack(spacing: 6) {
                        if viewModel.isCalculatingCombinedSizes {
                            ProgressView()
                                .controlSize(.mini)
                            Text("并发汇总关联残留 \(viewModel.combinedSizeCalculatedCount)/\(viewModel.installedApps.count)...")
                                .font(.system(size: 11))
                                .foregroundStyle(AppTheme.textSecondary)
                        } else {
                            Image(systemName: "chart.pie.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppTheme.brand)
                            Text("共 \(viewModel.displayedApps.count) 款 · 总占 \(ByteFormatter.string(from: viewModel.displayedCombinedBytes))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if viewModel.ignoredAppsCount > 0 {
                            Button {
                                viewModel.selectedSection = .safetyAudit
                            } label: {
                                Text("已忽略 \(viewModel.ignoredAppsCount) 款 ▸")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(AppTheme.brand)
                            }
                            .buttonStyle(.plain)
                            .help("前往白名单管理恢复已隐藏的应用")
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(AppTheme.headerFooterSurface)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(AppTheme.dividerLine)
                            .frame(height: 1)
                    }
                }
                .frame(width: 326)
                .background(AppTheme.sidebarBackground.opacity(0.45))

                // 细微垂直分割线
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(width: 1)

                // 右分栏：选中应用详情头卡 + 分级残留列表
                VStack(spacing: 0) {
                    if let app = viewModel.selectedApp {
                        // 应用详情概览卡区
                        VStack(spacing: 14) {
                            HStack(spacing: 16) {
                                Image(nsImage: app.icon)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 58, height: 58)
                                    .shadow(color: .black.opacity(0.10), radius: 5, y: 2)

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 7) {
                                        Text(app.displayName)
                                            .font(.system(size: 19, weight: .bold, design: .rounded))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)

                                        StatusTagPill(
                                            text: app.sourceSigningSummary,
                                            icon: app.installSource.icon,
                                            tone: app.installSource == .appStore ? .ocean : .emerald
                                        )

                                        Text("· v\(app.version)")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(AppTheme.textTertiary)
                                            .lineLimit(1)
                                    }

                                    Text(app.bundleIdentifier.isEmpty ? "无 Bundle Identifier" : app.bundleIdentifier)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(AppTheme.textSecondary)

                                    HStack(spacing: 6) {
                                        Image(systemName: "folder")
                                            .font(.system(size: 11))
                                            .foregroundStyle(AppTheme.textTertiary)
                                        Text(app.bundleURL.path)
                                            .font(.system(size: 11))
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Button("在访达中查看") {
                                            PermissionManager.revealInFinder(path: app.bundleURL.path)
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(AppTheme.brand)
                                    }
                                }

                                Spacer()

                                Button {
                                    viewModel.ignoreInstalledApp(app)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "eye.slash")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("加入白名单")
                                            .font(.system(size: 11.5, weight: .medium))
                                    }
                                }
                                .buttonStyle(SubtleSecondaryButtonStyle())
                                .help("将该应用加入永久忽略白名单，后续卸载与架构瘦身扫描不再显示")
                            }

                            // 三列空间拆分统计微卡
                            let assocBytes = viewModel.currentAppLeftovers
                                .filter { $0.category != .appBundle }
                                .reduce(Int64(0)) { $0 + $1.sizeBytes }

                            HStack(spacing: 10) {
                                MiniSpaceStatBox(
                                    label: "应用本体 (.app)",
                                    bytesText: ByteFormatter.string(from: app.bundleSizeBytes),
                                    icon: "app.fill",
                                    tone: .ocean
                                )
                                MiniSpaceStatBox(
                                    label: "检出关联残留 (\(max(0, viewModel.currentAppLeftovers.count - 1)) 处)",
                                    bytesText: ByteFormatter.string(from: assocBytes),
                                    icon: "externaldrive.fill.badge.timemachine",
                                    tone: assocBytes > 0 ? .amber : .slate
                                )
                                MiniSpaceStatBox(
                                    label: "当前勾选合计",
                                    bytesText: ByteFormatter.string(from: selectedLeftoverBytes),
                                    icon: "sparkles",
                                    tone: .accent
                                )
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 16)
                        .background(AppTheme.headerFooterSurface)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(AppTheme.dividerLine)
                                .frame(height: 1)
                        }

                        // 快捷勾选范围栏 + 重装保数据防丢聊天记录模式
                        let hasUserDataSelected = viewModel.currentAppLeftovers.contains {
                            $0.isSelected && ($0.category == .appSupport || $0.category == .containers || $0.category == .groupContainers || $0.category == .preferences)
                        }
                        let userDataBytes = viewModel.currentAppLeftovers
                            .filter { $0.isSelected && ($0.category == .appSupport || $0.category == .containers || $0.category == .groupContainers) }
                            .reduce(Int64(0)) { $0 + $1.sizeBytes }

                        let currentSelectedIDs = Set(viewModel.currentAppLeftovers.filter(\.isSelected).map(\.id))
                        let fullUninstallIDs = Set(
                            viewModel.currentAppLeftovers
                                .filter { $0.confidence == .exact || $0.confidence == .high }
                                .map(\.id)
                        )
                        let reinstallCategories: Set<LeftoverCategory> = [.appBundle, .caches, .savedState, .logsAndCrash, .httpWebKit]
                        let reinstallIDs = Set(
                            viewModel.currentAppLeftovers
                                .filter { ($0.confidence == .exact || $0.confidence == .high) && reinstallCategories.contains($0.category) }
                                .map(\.id)
                        )
                        let resetCategories: Set<LeftoverCategory> = [.caches, .preferences, .savedState, .logsAndCrash, .httpWebKit]
                        let resetIDs = Set(
                            viewModel.currentAppLeftovers
                                .filter { ($0.confidence == .exact || $0.confidence == .high) && resetCategories.contains($0.category) }
                                .map(\.id)
                        )

                        VStack(spacing: 0) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    Text("勾选策略")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(AppTheme.textTertiary)
                                        .fixedSize()

                                    SelectionPresetChip(
                                        title: "彻底卸载（推荐）",
                                        activeTitle: "彻底卸载",
                                        count: fullUninstallIDs.count,
                                        isActive: !fullUninstallIDs.isEmpty && currentSelectedIDs == fullUninstallIDs,
                                        isDisabled: fullUninstallIDs.isEmpty
                                    ) {
                                        viewModel.setAllLeftoversSelection(true, onlyExactAndHigh: true)
                                    }

                                    SelectionPresetChip(
                                        title: "重装修复保数据",
                                        count: reinstallIDs.count,
                                        isActive: !reinstallIDs.isEmpty && currentSelectedIDs == reinstallIDs,
                                        isDisabled: reinstallIDs.isEmpty
                                    ) {
                                        viewModel.setReinstallKeepUserDataSelection()
                                    }
                                    .help("仅勾选应用本体与纯缓存，100% 保留本地聊天记录、笔记归档、数据库连接与个人设置")

                                    SelectionPresetChip(
                                        title: "重置缓存与配置（保本体）",
                                        activeTitle: "重置缓存与配置",
                                        count: resetIDs.count,
                                        isActive: !resetIDs.isEmpty && currentSelectedIDs == resetIDs,
                                        isDisabled: resetIDs.isEmpty
                                    ) {
                                        viewModel.setResetAppConfigAndCacheSelection()
                                    }
                                    .help("保留 .app 应用本体与 Application Support / Containers 用户数据，仅将缓存、偏好设置与临时状态移入废纸篓")

                                    Button("全部取消") {
                                        viewModel.setAllLeftoversSelection(false)
                                    }
                                    .buttonStyle(SubtleSecondaryButtonStyle())
                                    .disabled(selectedLeftoverCount == 0)

                                    if hasAdminItemsSelected {
                                        StatusTagPill(
                                            text: "含系统级目录 · 清理时请求一次授权",
                                            icon: "lock.shield.fill",
                                            tone: .amber
                                        )
                                    }
                                }
                                .padding(.horizontal, 22)
                                .padding(.vertical, 10)
                            }

                            if hasUserDataSelected && (app.isSensitiveUserDataApp || userDataBytes >= 200_000_000) {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(AppTheme.ochre)
                                    Text("防丢数据提醒：当前勾选包含本地账号数据或聊天记录目录（\(ByteFormatter.string(from: userDataBytes))）。若您只是想「覆盖重装修复软件」，请点上方「重装修复保数据」！")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(AppTheme.ochre)
                                        .lineLimit(2)
                                    Spacer()
                                }
                                .padding(.horizontal, 22)
                                .padding(.bottom, 9)
                            }
                        }
                        .background(AppTheme.canvasBackground)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(AppTheme.dividerLine)
                                .frame(height: 1)
                        }

                        // 关联残留分组滚动列表
                        if viewModel.isScanningLeftovers {
                            VStack(spacing: 14) {
                                ProgressView()
                                    .controlSize(.large)
                                Text("正在深度穿透检索 ~/Library、/Library 与安装收据 (.bom)...")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if viewModel.currentAppLeftovers.isEmpty {
                            ContentUnavailableView(
                                "未检测到可清理条目",
                                systemImage: "checkmark.seal",
                                description: Text("该应用可能是受保护的系统组件或尚未产生关联文件")
                            )
                        } else {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 18) {
                                    ForEach(MatchConfidence.allCases, id: \.self) { conf in
                                        let groupItems = viewModel.currentAppLeftovers.filter { $0.confidence == conf }
                                        if !groupItems.isEmpty {
                                            VStack(alignment: .leading, spacing: 10) {
                                                ConfidenceSectionHeader(confidence: conf, count: groupItems.count)

                                                VStack(spacing: 0) {
                                                    ForEach(Array(groupItems.enumerated()), id: \.element.id) { idx, item in
                                                        LeftoverRowView(item: item) {
                                                            viewModel.toggleLeftoverSelection(itemID: item.id)
                                                        }
                                                        .padding(.horizontal, 14)
                                                        .padding(.vertical, 10)

                                                        if idx < groupItems.count - 1 {
                                                            Rectangle()
                                                                .fill(AppTheme.dividerLine)
                                                                .frame(height: 1)
                                                                .padding(.leading, 48)
                                                        }
                                                    }
                                                }
                                                .elevatedCard(padding: 0, cornerRadius: 12)
                                            }
                                        }
                                    }
                                }
                                .padding(22)
                            }
                        }

                        StickyActionFooter(
                            safetyHint: isResetOnlyMode
                                ? "保留应用本体 · 所选配置进废纸篓可还原"
                                : "仅移入废纸篓并留存台账 · 随时可还原",
                            selectedCount: selectedLeftoverCount,
                            selectedBytes: selectedLeftoverBytes,
                            buttonTitle: viewModel.isExecutingCleanup
                                ? "正在安全移入废纸篓..."
                                : (isResetOnlyMode ? "清理所选配置并移入废纸篓" : "连根移入废纸篓"),
                            isProcessing: viewModel.isExecutingCleanup,
                            isDestructive: !isResetOnlyMode,
                            buttonIcon: isResetOnlyMode ? "sparkles" : "trash.fill"
                        ) {
                            viewModel.showAppUninstallConfirm = true
                        }
                    } else {
                        ContentUnavailableView(
                            "从左侧选择一款应用检视残留明细",
                            systemImage: "sidebar.left",
                            description: Text("左侧已自动汇总「应用本体 + 关联残留」合并总体积，支持一键按残留大小排序揪出隐形空间大户")
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.canvasBackground)
            }
        }
        .confirmationDialog(
            isResetOnlyMode
                ? "确认清理「\(viewModel.selectedApp?.displayName ?? "")」所选缓存与配置（保留本体）？"
                : "确认将「\(viewModel.selectedApp?.displayName ?? "")」及关联残留移入废纸篓？",
            isPresented: $viewModel.showAppUninstallConfirm,
            titleVisibility: .visible
        ) {
            Button(
                isResetOnlyMode
                    ? "确认清理（保留本体 · 移入 \(selectedLeftoverCount) 项，\(ByteFormatter.string(from: selectedLeftoverBytes))）"
                    : "移入废纸篓（共 \(selectedLeftoverCount) 项，\(ByteFormatter.string(from: selectedLeftoverBytes))）",
                role: .destructive
            ) {
                Task { await viewModel.executeAppUninstall() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if isResetOnlyMode {
                Text("本次操作将保留「\(viewModel.selectedApp?.displayName ?? "")」应用本体（.app），仅把勾选的缓存、状态或配置项移入系统废纸篓。\n\n若清理后需要找回原配置，随时可在「清理审计日志」一键原位还原。")
            } else if let app = viewModel.selectedApp, app.isSensitiveUserDataApp {
                Text("注意：「\(app.displayName)」可能包含本地聊天记录、笔记归档或数据库连接配置！\n\n• 若准备彻底弃用该软件：点击移入废纸篓（清空废纸篓前仍可在「清理审计日志」一键放回原处）；\n• 若仅想重新安装修复软件：请点取消并改选「重装修复保数据」或「重置缓存与配置（保本体）」。")
            } else {
                Text("若目标应用正在运行将自动先优雅退出；所有文件均进入系统废纸篓，误删可在「清理审计日志」一键放回原处。")
            }
        }
        .onAppear {
            keyMonitor.attach(
                onMoveUp: {
                    viewModel.selectAdjacentApp(offset: -1)
                },
                onMoveDown: {
                    viewModel.selectAdjacentApp(offset: 1)
                },
                onQuickLook: {
                    guard let app = viewModel.selectedApp else { return false }
                    QuickLookPreviewController.shared.togglePreview(path: app.bundleURL.path)
                    return true
                }
            )
        }
        .onDisappear {
            keyMonitor.detach()
        }
        .task {
            if viewModel.installedApps.isEmpty && !viewModel.isScanningApps {
                await viewModel.loadInstalledApps()
            }
        }
    }

    private func shortSortLabel(_ order: AppSortOrder) -> String {
        switch order {
        case .combinedSizeDesc: return "总占用排序"
        case .leftoverSizeDesc: return "残留量排序"
        case .bundleSizeDesc: return "本体大小"
        case .nameAsc: return "名称 A-Z"
        case .recentModified: return "最近更新"
        }
    }
}

private struct AppListRowCard: View {
    let app: InstalledApp
    let maxBytes: Int64
    let isSelected: Bool
    let onSelect: () -> Void
    let onIgnore: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 11) {
                Image(nsImage: app.icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text(app.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isSelected ? AppTheme.brand : AppTheme.textPrimary)
                            .lineLimit(1)

                        AppSourceMiniBadge(source: app.installSource)

                        Spacer(minLength: 4)

                        Text(ByteFormatter.string(from: app.combinedTotalBytes))
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? AppTheme.brand : AppTheme.textPrimary)
                    }

                    ProportionalVolumeBar(
                        value: app.combinedTotalBytes,
                        maxTotal: maxBytes,
                        tint: (app.leftoverSizeBytes ?? 0) > 150_000_000 ? AppTheme.ochre : AppTheme.brand
                    )

                    HStack(spacing: 4) {
                        Text(app.bundleIdentifier.isEmpty ? app.name : app.bundleIdentifier)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: 4)

                        if let leftBytes = app.leftoverSizeBytes {
                            if leftBytes > 0 {
                                Text("残留 \(ByteFormatter.string(from: leftBytes))")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(leftBytes > 100_000_000 ? AppTheme.ochre : AppTheme.textSecondary)
                            } else {
                                Text("无残留")
                                    .font(.system(size: 10))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        } else {
                            Text("计算中...")
                                .font(.system(size: 10))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? AppTheme.selectedCardSurface : AppTheme.cardSurface)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? AppTheme.brand.opacity(0.35) : AppTheme.borderSubtle,
                        lineWidth: isSelected ? 1.2 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                PermissionManager.revealInFinder(path: app.bundleURL.path)
            } label: {
                Label("在访达中查看", systemImage: "folder")
            }
            Button {
                QuickLookPreviewController.copyPathToPasteboard(app.bundleURL.path)
            } label: {
                Label("复制应用路径", systemImage: "doc.on.doc")
            }
            if !app.bundleIdentifier.isEmpty {
                Button {
                    QuickLookPreviewController.copyPathToPasteboard(app.bundleIdentifier)
                } label: {
                    Label("复制 Bundle ID", systemImage: "tag")
                }
            }
            Divider()
            Button {
                onIgnore()
            } label: {
                Label("加入永久忽略白名单（不再显示）", systemImage: "eye.slash")
            }
        }
    }
}

/// 应用列表单行紧凑来源徽章（清晰区分 App Store 与外部安装）
private struct AppSourceMiniBadge: View {
    let source: AppInstallSource

    var body: some View {
        let isMAS = (source == .appStore)
        let fg = isMAS ? AppTheme.brandSecondary : AppTheme.textSecondary
        let bg = isMAS ? AppTheme.brandSecondary.opacity(0.12) : AppTheme.subtleFill

        HStack(spacing: 3) {
            Image(systemName: source.icon)
                .font(.system(size: 9, weight: .bold))
            Text(source.badgeText)
                .font(.system(size: 10, weight: .semibold))
        }
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2)
        .foregroundStyle(fg)
        .background(bg)
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// 左栏顶部安装来源快捷筛选条
private struct AppSourceFilterBar: View {
    @Binding var selection: AppSourceFilter
    let externalCount: Int
    let appStoreCount: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppSourceFilter.allCases) { mode in
                let isSelected = (selection == mode)
                let count: Int = {
                    switch mode {
                    case .all: return externalCount + appStoreCount
                    case .external: return externalCount
                    case .appStore: return appStoreCount
                    }
                }()

                Button {
                    selection = mode
                } label: {
                    HStack(spacing: 4) {
                        if mode == .appStore {
                            Image(systemName: "bag.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                        } else if mode == .external {
                            Image(systemName: "arrow.down.app.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        Text("\(mode.rawValue) \(count)")
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .rounded))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 25)
                    .foregroundStyle(isSelected ? AppTheme.brand : AppTheme.textSecondary)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(AppTheme.cardSurface)
                                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
                                }
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(AppTheme.subtleFill)
        .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }
}

private struct MiniSpaceStatBox: View {
    let label: String
    let bytesText: String
    let icon: String
    let tone: SemanticTone

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(tone.foreground)
                .frame(width: 28, height: 28)
                .background(tone.softBackground)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Text(bytesText)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
        }
    }
}

/// 全站复用的柔和高级单行残留条目组件
struct LeftoverRowView: View {
    let item: LeftoverItem
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CheckToggleBox(isChecked: item.isSelected, action: onToggle)

            Button(action: onToggle) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppTheme.subtleFill)
                            .frame(width: 32, height: 32)
                        Image(systemName: item.category.symbolName)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 8) {
                            Text(item.fileName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)

                            StatusTagPill(text: item.category.rawValue, tone: .slate)

                            if item.requiresAdmin {
                                StatusTagPill(text: "系统级需授权", icon: "lock.fill", tone: .amber)
                            }
                        }

                        Text(item.path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(item.matchReason)
                            .font(.system(size: 11))
                            .foregroundStyle(item.confidence == .heuristic ? AppTheme.ochre : AppTheme.textSecondary)
                    }

                    Spacer(minLength: 10)

                    Text(ByteFormatter.string(from: item.sizeBytes))
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            FinderRevealButton(path: item.path, tooltip: "在访达中定位核实该文件")
        }
        .interactiveHover(
            cornerRadius: 8,
            hoverFill: AppTheme.subtleFill.opacity(0.45),
            hoverBorder: .clear
        )
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                QuickLookPreviewController.shared.preview(path: item.path)
            } label: {
                Label("快速预览 (QuickLook)", systemImage: "eye")
            }
            Button {
                PermissionManager.revealInFinder(path: item.path)
            } label: {
                Label("在访达中显示", systemImage: "folder")
            }
            Button {
                QuickLookPreviewController.copyPathToPasteboard(item.path)
            } label: {
                Label("复制完整路径", systemImage: "doc.on.doc")
            }
            Divider()
            Button(action: onToggle) {
                Label(item.isSelected ? "取消勾选" : "勾选待清理", systemImage: item.isSelected ? "minus.circle" : "checkmark.circle")
            }
        }
    }
}

struct ConfidenceSectionHeader: View {
    let confidence: MatchConfidence
    let count: Int

    var tone: SemanticTone {
        switch confidence {
        case .exact: return .emerald
        case .high: return .ocean
        case .heuristic: return .amber
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tone.foreground)
                .frame(width: 7.5, height: 7.5)

            Text(confidence.rawValue)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)

            StatusTagPill(text: "\(count) 项", tone: tone)

            if confidence == .heuristic {
                Text("默认不勾选 · 建议点击右侧图标在访达核实后再决定")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.ochre)
            }

            Spacer()
        }
        .padding(.horizontal, 4)
    }
}
