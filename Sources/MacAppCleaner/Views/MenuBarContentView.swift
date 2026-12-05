import SwiftUI
import AppKit

/// 右上角菜单栏常驻状态图标与实时剩余容量/内存标签（独立订阅监控器，实现零延迟动态刷新）
struct MenuBarStatusLabelView: View {
    @ObservedObject var watcher: TrashWatcher
    @ObservedObject var diskMonitor: DiskSpaceMonitor
    @ObservedObject var memoryMonitor: MemoryPressureMonitor

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconSymbolName)
            if let statusText = combinedStatusText {
                Text(statusText)
                    .monospacedDigit()
            }
        }
    }

    private var combinedStatusText: String? {
        var parts: [String] = []
        if diskMonitor.showAvailableInMenuBar, diskMonitor.snapshot.totalBytes > 0 {
            parts.append(diskMonitor.snapshot.compactAvailableText)
        }
        if memoryMonitor.showMemoryPercentInMenuBar, memoryMonitor.snapshot.totalBytes > 0 {
            parts.append("内存\(memoryMonitor.snapshot.usedPercentageInt)%")
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    private var iconSymbolName: String {
        if diskMonitor.isBelowAlertThreshold
            || diskMonitor.currentHealthLevel == .critical
            || memoryMonitor.snapshot.pressureLevel == .critical {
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

/// 分段三色物理内存压力进度条（清晰区分应用内存、系统联动内存与压缩内存）
private struct MemoryPressureSegmentedBar: View {
    let snapshot: SystemMemorySnapshot

    var body: some View {
        let total = max(1.0, Double(snapshot.totalBytes))
        let appFrac = min(1.0, max(0.0, Double(snapshot.appMemoryBytes) / total))
        let wiredFrac = min(max(0.0, 1.0 - appFrac), max(0.0, Double(snapshot.wiredBytes) / total))
        let compFrac = min(max(0.0, 1.0 - appFrac - wiredFrac), max(0.0, Double(snapshot.compressedBytes) / total))

        let appColor: Color = {
            switch snapshot.pressureLevel {
            case .normal:   return AppTheme.sage
            case .warning:  return AppTheme.ochre
            case .critical: return AppTheme.danger
            }
        }()

        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.subtleFill)

                HStack(spacing: 1) {
                    if appFrac > 0.005 {
                        Rectangle()
                            .fill(appColor)
                            .frame(width: max(3, w * appFrac))
                    }
                    if wiredFrac > 0.005 {
                        Rectangle()
                            .fill(AppTheme.brand)
                            .frame(width: max(3, w * wiredFrac))
                    }
                    if compFrac > 0.005 {
                        Rectangle()
                            .fill(AppTheme.brandSecondary)
                            .frame(width: max(3, w * compFrac))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 7)
    }
}

/// 右上角菜单栏实时磁盘容量 + 内存压力与 Top 3 内存大户速控面板（全程零 @State 宏）
struct MenuBarContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var loginItemManager: LoginItemManager
    @ObservedObject private var watcher: TrashWatcher
    @ObservedObject private var diskMonitor: DiskSpaceMonitor
    @ObservedObject private var memoryMonitor: MemoryPressureMonitor

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    init(viewModel: AppViewModel, loginItemManager: LoginItemManager) {
        self.viewModel = viewModel
        self.loginItemManager = loginItemManager
        self.watcher = viewModel.trashWatcher
        self.diskMonitor = viewModel.diskMonitor
        self.memoryMonitor = viewModel.memoryMonitor
    }

    var body: some View {
        let snap = diskMonitor.snapshot
        let health = diskMonitor.currentHealthLevel
        let memSnap = memoryMonitor.snapshot

        VStack(alignment: .leading, spacing: 10) {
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
                    Text(watcher.isMonitoring ? "磁盘与内存实时守护中" : "废纸篓监听已暂停")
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
                    memoryMonitor.refreshAsync(includeTopProcesses: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle((diskMonitor.isRefreshing || memoryMonitor.isRefreshing) ? AppTheme.brand : AppTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(AppTheme.subtleFill)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("立即刷新磁盘容量与内存排行")
            }

            // 2. 启动盘容量核心仪表盘卡片
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 13) {
                    DiskUsageRingGauge(
                        usedRatio: snap.usedRatio,
                        healthLevel: health,
                        diameter: 60,
                        lineWidth: 6.5
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "internaldrive.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                            Text(snap.volumeName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if snap.trashBytes > 0 {
                                Button {
                                    dismiss()
                                    PermissionManager.openTrashInFinder()
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "trash.fill")
                                            .font(.system(size: 9.5))
                                        Text(ByteFormatter.string(from: snap.trashBytes))
                                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                    }
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2.5)
                                    .foregroundStyle(AppTheme.ochre)
                                    .background(AppTheme.ochre.opacity(0.11))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("点击打开系统废纸篓")
                            }
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(ByteFormatter.string(from: snap.availableImportantBytes))
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(health == .critical ? AppTheme.danger : (health == .caution ? AppTheme.ochre : AppTheme.textPrimary))
                            Text("可用")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        Text("已用 \(ByteFormatter.string(from: snap.usedBytes)) / 总计 \(ByteFormatter.string(from: snap.totalBytes))")
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                    }
                }

                if diskMonitor.isBelowAlertThreshold {
                    HStack(spacing: 6) {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.danger)
                        Text("可用空间低于 \(diskMonitor.lowSpaceThreshold.rawValue) GB 预警线，建议执行安全体检。")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(AppTheme.danger)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.danger.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
            .elevatedCard(padding: 11, cornerRadius: 12)

            // 3. 实时物理内存压力条 + Top 3 内存大户一键温和退出舱
            VStack(alignment: .leading, spacing: 8.5) {
                HStack(spacing: 6) {
                    Image(systemName: "memorychip.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(memoryPressureColor(memSnap.pressureLevel))

                    Text("物理内存 \(ByteFormatter.string(from: memSnap.usedBytes)) / \(ByteFormatter.string(from: memSnap.totalBytes))")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)

                    Spacer()

                    StatusTagPill(
                        text: memSnap.pressureLevel.badgeText,
                        tone: memoryPressureTone(memSnap.pressureLevel)
                    )
                }

                MemoryPressureSegmentedBar(snapshot: memSnap)

                HStack(spacing: 10) {
                    MemoryLegendDot(color: memoryPressureColor(memSnap.pressureLevel), text: "应用 \(ByteFormatter.compactDiskString(from: memSnap.appMemoryBytes))")
                    MemoryLegendDot(color: AppTheme.brand, text: "联动 \(ByteFormatter.compactDiskString(from: memSnap.wiredBytes))")
                    MemoryLegendDot(color: AppTheme.brandSecondary, text: "压缩 \(ByteFormatter.compactDiskString(from: memSnap.compressedBytes))")
                    Spacer(minLength: 0)
                    if memSnap.swapUsedBytes >= 268_435_456 {
                        Text("交换 \(ByteFormatter.compactDiskString(from: memSnap.swapUsedBytes))")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.ochre)
                    }
                }

                if !memSnap.topConsumers.isEmpty {
                    Rectangle()
                        .fill(AppTheme.dividerLine)
                        .frame(height: 1)

                    VStack(spacing: 5.5) {
                        ForEach(memSnap.topConsumers) { appItem in
                            let isQuitting = (memoryMonitor.quittingAppID == appItem.id)
                            HStack(spacing: 8) {
                                Image(nsImage: appItem.icon)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 20, height: 20)

                                VStack(alignment: .leading, spacing: 0.5) {
                                    Text(appItem.name)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    if appItem.processCount > 1 {
                                        Text("含 \(appItem.processCount) 个关联进程合计")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }
                                }

                                Spacer(minLength: 4)

                                Text(ByteFormatter.string(from: appItem.footprintBytes))
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textSecondary)

                                Button {
                                    memoryMonitor.gentleQuitConsumer(appItem)
                                } label: {
                                    if isQuitting {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .frame(width: 34, height: 20)
                                    } else {
                                        Text("退出")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .foregroundStyle(AppTheme.brand)
                                            .background(AppTheme.brand.opacity(0.10))
                                            .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(memoryMonitor.quittingAppID != nil)
                                .help("发送标准温和退出信号（若有未保存文档会自动提示保存，绝不强制杀死丢稿）")
                            }
                        }
                    }
                }

                if let feedback = memoryMonitor.lastQuitFeedback {
                    Text(feedback)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppTheme.sage)
                        .lineLimit(2)
                }
            }
            .elevatedCard(padding: 11, cornerRadius: 12)

            // 4. 高频清理快捷直达网格 (2x2)
            VStack(spacing: 6.5) {
                HStack(spacing: 6.5) {
                    MenuBarQuickActionTile(
                        icon: "bolt.heart.fill",
                        title: "一键安全体检",
                        subtitle: "零风险释放纯缓存",
                        tint: AppTheme.sage
                    ) {
                        jumpToMainSection(.smartCare) {
                            await viewModel.runSmartCareScan()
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

                HStack(spacing: 6.5) {
                    MenuBarQuickActionTile(
                        icon: "chart.pie.fill",
                        title: "磁盘空间透视",
                        subtitle: "逐层定位大目录",
                        tint: AppTheme.brand
                    ) {
                        jumpToMainSection(.spaceLens) {
                            if viewModel.spaceLensRootNode == nil {
                                await viewModel.runSpaceLensScan()
                            }
                        }
                    }

                    MenuBarQuickActionTile(
                        icon: "cross.case.fill",
                        title: "实用急救工具箱",
                        subtitle: "释放快照与修复",
                        tint: AppTheme.ochre
                    ) {
                        jumpToMainSection(.systemToolbox) {
                            await viewModel.scanLocalTimeMachineSnapshots()
                        }
                    }
                }
            }

            // 5. 低空间预警档位与常驻守护开关
            VStack(alignment: .leading, spacing: 7.5) {
                HStack {
                    Label("低空间提醒线", systemImage: "bell.badge")
                        .font(.system(size: 11.5, weight: .medium))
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
                    .frame(width: 146)
                }

                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)

                MenuBarCompactSwitchRow(
                    title: "在菜单栏显示磁盘剩余容量",
                    isOn: $diskMonitor.showAvailableInMenuBar
                )

                MenuBarCompactSwitchRow(
                    title: "在菜单栏并排显示内存占用 %",
                    isOn: $memoryMonitor.showMemoryPercentInMenuBar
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
                                .font(.system(size: 10.5))
                            Text("前往系统「登录项」批准后台常驻权限...")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.ochre)
                    }
                    .buttonStyle(.plain)
                }
            }
            .elevatedCard(padding: 10, cornerRadius: 11)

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
        .padding(13)
        .frame(width: 356)
        .background(AppTheme.canvasBackground)
        .onAppear {
            diskMonitor.refreshAsync()
            memoryMonitor.refreshAsync(includeTopProcesses: true)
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

    private func memoryPressureTone(_ level: MemoryPressureLevel) -> SemanticTone {
        switch level {
        case .normal:   return .emerald
        case .warning:  return .amber
        case .critical: return .crimson
        }
    }

    private func memoryPressureColor(_ level: MemoryPressureLevel) -> Color {
        switch level {
        case .normal:   return AppTheme.sage
        case .warning:  return AppTheme.ochre
        case .critical: return AppTheme.danger
        }
    }
}

private struct MemoryLegendDot: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textTertiary)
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
                        .frame(width: 27, height: 27)
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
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
            .padding(.vertical, 7.5)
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
