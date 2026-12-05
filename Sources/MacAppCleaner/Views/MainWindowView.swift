import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var loginItemManager: LoginItemManager
    @Environment(\.openWindow) private var openWindow

    private let primarySections: [SidebarSection] = [
        .smartCare, .uninstaller, .universalThinning, .systemJunk, .spaceLens, .largeAndDuplicates, .developerCaches, .orphans
    ]

    private let guardianSections: [SidebarSection] = [
        .systemToolbox, .daemonsAndReceipts, .trashMonitor, .safetyAudit, .history
    ]

    var body: some View {
        HStack(spacing: 0) {
            // 左侧自定义固定宽度导航栏（彻底告别 NavigationSplitView 标题跨栏溢出与分割线错位）
            VStack(spacing: 0) {
                // 左上角 84pt 顶栏（支持单击拖拽窗口、双击自动最大化/还原，同时避让左上角红黄绿交通灯按钮）
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 11) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [AppTheme.brand, AppTheme.brandSecondary],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 34, height: 34)
                                .shadow(color: AppTheme.brand.opacity(0.22), radius: 4, y: 2)

                            Image(systemName: "sparkles.rectangle.stack.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("MacAppCleaner")
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("专有深度清理引擎")
                                .font(.system(size: 10.5, weight: .medium))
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

                // 中部纯净单色调分组导航菜单（告别杂乱彩虹图标，选中态统一皇家靛蓝胶囊）
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        SidebarGroupBlock(
                            groupTitle: "空间深度清理",
                            sections: primarySections,
                            selectedSection: viewModel.selectedSection
                        ) { chosen in
                            viewModel.selectedSection = chosen
                        }

                        SidebarGroupBlock(
                            groupTitle: "系统守护与安全审计",
                            sections: guardianSections,
                            selectedSection: viewModel.selectedSection
                        ) { chosen in
                            viewModel.selectedSection = chosen
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 16)
                }

                Spacer(minLength: 8)

                // 底部圆角容量与安全运行状态舱
                SidebarBottomStatusPod(
                    diskMonitor: viewModel.diskMonitor,
                    watcher: viewModel.trashWatcher,
                    loginItemManager: loginItemManager,
                    onTapDisk: {
                        viewModel.selectedSection = .trashMonitor
                    },
                    onTapSafety: {
                        viewModel.selectedSection = .safetyAudit
                    }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
            .frame(width: 244)
            .background(AppTheme.sidebarBackground)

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

                // 权限与结果提示条放置在底部状态通知位或柔和内嵌，绝不破坏顶部 84pt 黄金对齐线！
                if let banner = viewModel.statusBanner {
                    CleanupStatusToast(banner: banner) {
                        viewModel.statusBanner = nil
                    }
                }

                if !viewModel.hasFullDiskAccess {
                    FullDiskAccessBanner(onOpenSettings: {
                        PermissionManager.openFullDiskAccessSettings()
                    }, onRevealApp: {
                        PermissionManager.revealCurrentApplicationInFinder()
                    }, onRecheck: {
                        viewModel.refreshPermissionState()
                    })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.canvasBackground)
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
        .task {
            if viewModel.installedApps.isEmpty {
                await viewModel.loadInstalledApps()
            }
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

private struct SidebarGroupBlock: View {
    let groupTitle: String
    let sections: [SidebarSection]
    let selectedSection: SidebarSection
    let onSelect: (SidebarSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(groupTitle)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(sections) { section in
                let isSelected = (selectedSection == section)
                Button {
                    onSelect(section)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.icon)
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? AppTheme.brand : AppTheme.textSecondary)
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(section.rawValue)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? AppTheme.brand : AppTheme.textPrimary)
                            Text(section.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(isSelected ? AppTheme.brand.opacity(0.80) : AppTheme.textTertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(AppTheme.selectedCardSurface)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(AppTheme.brand.opacity(0.18), lineWidth: 1)
                                }
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct FullDiskAccessBanner: View {
    let onOpenSettings: () -> Void
    let onRevealApp: () -> Void
    let onRecheck: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppTheme.ochre)

            Text("开启「完全磁盘访问权限」可完整扫描 ~/Library/Containers 沙盒容器残留")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            Spacer()

            Button("定位本应用", action: onRevealApp)
                .buttonStyle(SubtleSecondaryButtonStyle())

            Button("打开系统设置授权", action: onOpenSettings)
                .buttonStyle(BrandPrimaryButtonStyle())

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

private struct CleanupStatusToast: View {
    let banner: StatusBanner
    let onDismiss: () -> Void

    var body: some View {
        let toneColor = banner.isWarning ? AppTheme.ochre : AppTheme.sage
        HStack(spacing: 12) {
            Image(systemName: banner.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(toneColor)

            Text("\(banner.title)：\(banner.detail)")
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer()

            Button("打开废纸篓") {
                PermissionManager.openTrashInFinder()
            }
            .buttonStyle(SubtleSecondaryButtonStyle())

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)
        .background(toneColor.opacity(0.09))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(toneColor.opacity(0.20))
                .frame(height: 1)
        }
    }
}

private struct SidebarBottomStatusPod: View {
    @ObservedObject var diskMonitor: DiskSpaceMonitor
    @ObservedObject var watcher: TrashWatcher
    @ObservedObject var loginItemManager: LoginItemManager
    let onTapDisk: () -> Void
    let onTapSafety: () -> Void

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

            HStack(spacing: 7) {
                Circle()
                    .fill(watcher.isMonitoring ? AppTheme.sage : AppTheme.ochre)
                    .frame(width: 6.5, height: 6.5)
                Text(watcher.isMonitoring ? "废纸篓监听运行中" : "废纸篓监听已暂停")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
            }

            HStack(spacing: 7) {
                Circle()
                    .fill(loginItemManager.autoStartState == .enabled ? AppTheme.sage : AppTheme.textTertiary.opacity(0.5))
                    .frame(width: 6.5, height: 6.5)
                Text(loginItemManager.autoStartState.statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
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
