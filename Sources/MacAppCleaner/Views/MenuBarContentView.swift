import SwiftUI
import AppKit

/// 右上角菜单栏常驻状态图标与实时剩余容量标签（独立订阅 DiskSpaceMonitor 与 TrashWatcher，实现零延迟动态刷新）
struct MenuBarStatusLabelView: View {
    @ObservedObject var watcher: TrashWatcher
    @ObservedObject var diskMonitor: DiskSpaceMonitor

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconSymbolName)
            if diskMonitor.showAvailableInMenuBar, diskMonitor.snapshot.totalBytes > 0 {
                Text(diskMonitor.snapshot.compactAvailableText)
                    .monospacedDigit()
            }
        }
    }

    private var iconSymbolName: String {
        if diskMonitor.isBelowAlertThreshold || diskMonitor.currentHealthLevel == .critical {
            return "externaldrive.fill.badge.exclamationmark"
        }
        return watcher.isMonitoring ? "internaldrive.fill" : "internaldrive"
    }
}

/// 可复用的高颜值圆环磁盘占用率仪表盘（同时供菜单栏悬浮窗与主界面守护页调用）
struct DiskUsageRingGauge: View {
    let usedRatio: Double
    let healthLevel: DiskHealthLevel
    var diameter: CGFloat = 68
    var lineWidth: CGFloat = 7.5

    private var ringColor: Color {
        switch healthLevel {
        case .healthy:  return AppTheme.brand
        case .caution:  return AppTheme.ochre
        case .critical: return AppTheme.danger
        }
    }

    private var secondaryRingColor: Color {
        switch healthLevel {
        case .healthy:  return AppTheme.brandSecondary
        case .caution:  return AppTheme.ochre.opacity(0.82)
        case .critical: return AppTheme.danger.opacity(0.82)
        }
    }

    var body: some View {
        let clamped = min(1.0, max(0.02, usedRatio))
        let pct = Int((min(1.0, max(0.0, usedRatio)) * 100.0).rounded())

        ZStack {
            Circle()
                .stroke(AppTheme.subtleFill, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    AngularGradient(
                        colors: [ringColor, secondaryRingColor, ringColor],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            VStack(spacing: 0) {
                Text("\(pct)%")
                    .font(.system(size: diameter * 0.235, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textPrimary)
                Text("已用")
                    .font(.system(size: max(9.5, diameter * 0.145), weight: .medium))
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// 右上角菜单栏实时磁盘容量仪表盘与快捷清理面板（.menuBarExtraStyle(.window) 原生浮窗）
struct MenuBarContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var loginItemManager: LoginItemManager
    @ObservedObject private var watcher: TrashWatcher
    @ObservedObject private var diskMonitor: DiskSpaceMonitor

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    init(viewModel: AppViewModel, loginItemManager: LoginItemManager) {
        self.viewModel = viewModel
        self.loginItemManager = loginItemManager
        self.watcher = viewModel.trashWatcher
        self.diskMonitor = viewModel.diskMonitor
    }

    var body: some View {
        let snap = diskMonitor.snapshot
        let health = diskMonitor.currentHealthLevel

        VStack(alignment: .leading, spacing: 12) {
            // 1. 顶部品牌标识与实时刷新栏
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [AppTheme.brand, AppTheme.brandSecondary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 26, height: 26)
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("MacAppCleaner")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(watcher.isMonitoring ? "废纸篓与磁盘实时守护中" : "废纸篓监听已暂停")
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textTertiary)
                }

                Spacer()

                StatusTagPill(
                    text: health.badgeText,
                    icon: health == .healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    tone: healthTone(health)
                )

                Button {
                    diskMonitor.refreshAsync()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(diskMonitor.isRefreshing ? AppTheme.brand : AppTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(AppTheme.subtleFill)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("立即刷新磁盘与废纸篓容量")
            }

            // 2. 启动盘容量核心仪表盘卡片
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    DiskUsageRingGauge(
                        usedRatio: snap.usedRatio,
                        healthLevel: health,
                        diameter: 66,
                        lineWidth: 7
                    )

                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 6) {
                            Image(systemName: "internaldrive.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                            Text(snap.volumeName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(ByteFormatter.string(from: snap.availableImportantBytes))
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(health == .critical ? AppTheme.danger : (health == .caution ? AppTheme.ochre : AppTheme.textPrimary))
                            Text("可用")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        Text("已用 \(ByteFormatter.string(from: snap.usedBytes))  ·  总计 \(ByteFormatter.string(from: snap.totalBytes))")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)

                        if snap.purgeableBytes >= 500_000_000 {
                            Text("含系统可自动释放弹性空间 \(ByteFormatter.string(from: snap.purgeableBytes))")
                                .font(.system(size: 10))
                                .foregroundStyle(AppTheme.brand)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }

                if diskMonitor.isBelowAlertThreshold {
                    HStack(spacing: 7) {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppTheme.danger)
                        Text("可用空间已低于设定的 \(diskMonitor.lowSpaceThreshold.rawValue) GB 预警线，建议清理缓存或倾倒废纸篓。")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.danger.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .elevatedCard(padding: 12, cornerRadius: 12)

            // 3. 系统废纸篓实时占用与一键打开
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(snap.trashBytes > 0 ? AppTheme.ochre.opacity(0.12) : AppTheme.subtleFill)
                        .frame(width: 32, height: 32)
                    Image(systemName: snap.trashBytes > 0 ? "trash.fill" : "trash")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(snap.trashBytes > 0 ? AppTheme.ochre : AppTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("系统废纸篓 (~/.Trash)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(snap.trashItemCount > 0
                         ? "共 \(snap.trashItemCount) 个项目 · 占 \(ByteFormatter.string(from: snap.trashBytes))"
                         : "当前已清空 · 0 字节")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                Button("打开废纸篓") {
                    dismiss()
                    PermissionManager.openTrashInFinder()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
            }
            .elevatedCard(padding: 10, cornerRadius: 11)

            // 4. 高频清理快捷直达网格 (2x2)
            VStack(spacing: 7) {
                HStack(spacing: 7) {
                    MenuBarQuickActionTile(
                        icon: "wand.and.stars",
                        title: "日常缓存扫描",
                        subtitle: "安全释放纯缓存",
                        tint: AppTheme.brand
                    ) {
                        jumpToMainSection(.systemJunk) {
                            await viewModel.runSystemJunkScan()
                        }
                    }

                    MenuBarQuickActionTile(
                        icon: "square.grid.2x2.fill",
                        title: "应用连根卸载",
                        subtitle: "本体 + 残留同清",
                        tint: AppTheme.brandSecondary
                    ) {
                        jumpToMainSection(.uninstaller) {
                            if viewModel.installedApps.isEmpty {
                                await viewModel.loadInstalledApps()
                            }
                        }
                    }
                }

                HStack(spacing: 7) {
                    MenuBarQuickActionTile(
                        icon: "chart.pie.fill",
                        title: "磁盘空间透视",
                        subtitle: "逐层定位大目录",
                        tint: AppTheme.sage
                    ) {
                        jumpToMainSection(.spaceLens) {
                            if viewModel.spaceLensRootNode == nil {
                                await viewModel.runSpaceLensScan()
                            }
                        }
                    }

                    MenuBarQuickActionTile(
                        icon: "clock.arrow.circlepath",
                        title: "审计与一键还原",
                        subtitle: "误删放回原处",
                        tint: AppTheme.ochre
                    ) {
                        jumpToMainSection(.history, asyncAction: nil)
                    }
                }
            }

            // 5. 低空间预警档位与常驻守护开关
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("低空间提醒线", systemImage: "bell.badge")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Picker("", selection: $diskMonitor.lowSpaceThreshold) {
                        ForEach(LowSpaceThreshold.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 148)
                }

                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)

                MenuBarCompactSwitchRow(
                    title: "在菜单栏图标旁显示剩余容量",
                    isOn: $diskMonitor.showAvailableInMenuBar
                )

                MenuBarCompactSwitchRow(
                    title: "废纸篓拖入应用自动弹窗清残留",
                    isOn: Binding(
                        get: { watcher.isMonitoring },
                        set: { enabled in
                            if enabled {
                                watcher.startMonitoring()
                            } else {
                                watcher.stopMonitoring()
                            }
                        }
                    )
                )

                MenuBarCompactSwitchRow(
                    title: "开机自动静默驻留右上角菜单栏",
                    isOn: Binding(
                        get: { loginItemManager.autoStartState.isEnabledOrPending },
                        set: { enabled in
                            loginItemManager.setLaunchAtLogin(enabled)
                        }
                    )
                )

                if loginItemManager.autoStartState == .requiresSystemApproval {
                    Button {
                        dismiss()
                        loginItemManager.openSystemLoginItemsSettings()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 11))
                            Text("前往系统「登录项」批准后台常驻权限...")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.ochre)
                    }
                    .buttonStyle(.plain)
                }
            }
            .elevatedCard(padding: 11, cornerRadius: 11)

            // 6. 底部主控制台与退出栏
            HStack(spacing: 8) {
                Button {
                    dismiss()
                    openWindow(id: "main-window")
                    AppDelegate.shared?.showMainConsoleWindow()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "macwindow")
                            .font(.system(size: 12, weight: .semibold))
                        Text("打开主控制台")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .keyboardShortcut("o")

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Text("退出")
                        .padding(.horizontal, 4)
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 348)
        .background(AppTheme.canvasBackground)
        .onAppear {
            diskMonitor.refreshAsync()
            loginItemManager.refreshStatus()
        }
    }

    private func jumpToMainSection(_ section: SidebarSection, asyncAction: (() async -> Void)?) {
        dismiss()
        viewModel.selectedSection = section
        openWindow(id: "main-window")
        AppDelegate.shared?.showMainConsoleWindow()
        if let asyncAction {
            Task {
                await asyncAction()
            }
        }
    }

    private func healthTone(_ level: DiskHealthLevel) -> SemanticTone {
        switch level {
        case .healthy:  return .emerald
        case .caution:  return .amber
        case .critical: return .crimson
        }
    }
}

private struct MenuBarQuickActionTile: View {
    let icon: String
    let title: String
    let subtitle: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.12))
                        .frame(width: 28, height: 28)
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct MenuBarCompactSwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(AppTheme.brand)
        }
    }
}
