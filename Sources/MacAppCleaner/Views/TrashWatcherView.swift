import SwiftUI

struct TrashWatcherView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var loginItemManager: LoginItemManager
    @ObservedObject private var watcher: TrashWatcher
    @ObservedObject private var diskMonitor: DiskSpaceMonitor
    @ObservedObject private var memoryMonitor: MemoryPressureMonitor
    @ObservedObject private var cpuMonitor: CPUUsageMonitor

    init(viewModel: AppViewModel, loginItemManager: LoginItemManager) {
        self.viewModel = viewModel
        self.loginItemManager = loginItemManager
        self.watcher = viewModel.trashWatcher
        self.diskMonitor = viewModel.diskMonitor
        self.memoryMonitor = viewModel.memoryMonitor
        self.cpuMonitor = viewModel.cpuMonitor
    }

    var body: some View {
        let snap = diskMonitor.snapshot
        let health = diskMonitor.currentHealthLevel

        VStack(spacing: 0) {
            PageHeroHeader(
                icon: watcher.isMonitoring ? "trash.circle.fill" : "trash.slash.circle.fill",
                iconTone: watcher.isMonitoring ? .emerald : .slate,
                title: "菜单栏容量仪表盘与废纸篓守护",
                subtitle: "实时监控磁盘空间与低空间预警，自动清残留"
            ) {
                HStack(spacing: 12) {
                    Button {
                        PermissionManager.openTrashInFinder()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("打开废纸篓")
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Button {
                        viewModel.isManualTrashScanning = true
                        Task {
                            _ = await watcher.scanExistingAppsInTrashNow()
                            viewModel.isManualTrashScanning = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(viewModel.isManualTrashScanning ? "扫描中..." : "排查废纸篓现有应用")
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(viewModel.isManualTrashScanning)

                    Toggle("实时监听", isOn: Binding(
                        get: { watcher.isMonitoring },
                        set: { enabled in
                            if enabled {
                                watcher.startMonitoring()
                            } else {
                                watcher.stopMonitoring()
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .tint(AppTheme.brand)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 顶部全景磁盘容量仪表盘 + 低空间提醒配置卡片
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 20) {
                            DiskUsageRingGauge(
                                usedRatio: snap.usedRatio,
                                healthLevel: health,
                                diameter: 76,
                                lineWidth: 8
                            )

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Text(snap.volumeName)
                                        .font(.system(size: 15, weight: .bold, design: .rounded))
                                        .foregroundStyle(AppTheme.textPrimary)

                                    StatusTagPill(
                                        text: health.badgeText,
                                        icon: health == .healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                        tone: healthTone(health)
                                    )
                                }

                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text("剩余可用")
                                            .font(.system(size: 12))
                                            .foregroundStyle(AppTheme.textSecondary)
                                        Text(ByteFormatter.string(from: snap.availableImportantBytes))
                                            .font(.system(size: 18, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(health == .critical ? AppTheme.danger : (health == .caution ? AppTheme.ochre : AppTheme.brand))
                                    }

                                    Text("已用 \(ByteFormatter.string(from: snap.usedBytes)) / 总计 \(ByteFormatter.string(from: snap.totalBytes))")
                                        .font(.system(size: 12))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textSecondary)

                                    Text("废纸篓 \(snap.trashItemCount) 项 (\(ByteFormatter.string(from: snap.trashBytes)))")
                                        .font(.system(size: 12))
                                        .monospacedDigit()
                                        .foregroundStyle(snap.trashBytes > 0 ? AppTheme.ochre : AppTheme.textTertiary)
                                }

                                Text(snap.purgeableBytes >= 500_000_000
                                     ? "数据口径与 macOS「系统设置 → 储存空间」一致（含系统可自动释放弹性空间 \(ByteFormatter.string(from: snap.purgeableBytes))，每 60 秒静默校准）"
                                     : "数据口径与 macOS「系统设置 → 储存空间」一致（每 60 秒及清理/倾倒废纸篓后自动静默校准）")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }

                            Spacer()

                            Button {
                                diskMonitor.refreshAsync()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(diskMonitor.isRefreshing ? "校准中..." : "刷新容量")
                                }
                            }
                            .buttonStyle(SubtleSecondaryButtonStyle())
                            .disabled(diskMonitor.isRefreshing)
                        }

                        Rectangle()
                            .fill(AppTheme.dividerLine)
                            .frame(height: 1)

                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) {
                                HStack(spacing: 8) {
                                    Image(systemName: "bell.badge.fill")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(diskMonitor.lowSpaceThreshold == .disabled ? AppTheme.textTertiary : AppTheme.brand)

                                    Text("低空间提醒阈值：")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .fixedSize()

                                    Picker("", selection: $diskMonitor.lowSpaceThreshold) {
                                        ForEach(LowSpaceThreshold.allCases) { option in
                                            Text(option.label).tag(option)
                                        }
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .frame(width: 155)
                                }

                                Spacer(minLength: 8)

                                HStack(spacing: 12) {
                                    Toggle("磁盘容量", isOn: $diskMonitor.showAvailableInMenuBar)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .tint(AppTheme.brand)
                                        .fixedSize()

                                    Toggle("内存 %", isOn: $memoryMonitor.showMemoryPercentInMenuBar)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .tint(AppTheme.brand)
                                        .fixedSize()

                                    Toggle("CPU %", isOn: $cpuMonitor.showCPUPercentInMenuBar)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .tint(AppTheme.brand)
                                        .fixedSize()
                                }
                            }

                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(systemName: "bell.badge.fill")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(diskMonitor.lowSpaceThreshold == .disabled ? AppTheme.textTertiary : AppTheme.brand)

                                    Text("低空间提醒阈值：")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)

                                    Picker("", selection: $diskMonitor.lowSpaceThreshold) {
                                        ForEach(LowSpaceThreshold.allCases) { option in
                                            Text(option.label).tag(option)
                                        }
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .frame(width: 155)
                                }

                                HStack(spacing: 16) {
                                    Toggle("菜单栏显示磁盘容量", isOn: $diskMonitor.showAvailableInMenuBar)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .tint(AppTheme.brand)

                                    Toggle("并排显示内存 %", isOn: $memoryMonitor.showMemoryPercentInMenuBar)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .tint(AppTheme.brand)

                                    Toggle("并排显示 CPU %", isOn: $cpuMonitor.showCPUPercentInMenuBar)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .tint(AppTheme.brand)
                                }
                            }
                        }
                    }
                    .elevatedCard(padding: 18, cornerRadius: 14)

                    // 双列常驻配置仪表盘卡片
                    HStack(alignment: .top, spacing: 16) {
                        // 左卡：SMAppService 开机自启
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(AppTheme.brand.opacity(0.11))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: "power.circle.fill")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(AppTheme.brand)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text("开机自动启动 (SMAppService)")
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        StatusTagPill(
                                            text: loginItemManager.autoStartState.statusText,
                                            tone: loginBadgeTone
                                        )
                                    }
                                    Text("随 macOS 登录自动启动菜单栏容量盘与废纸篓监听")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                }

                                Spacer()

                                Toggle("", isOn: Binding(
                                    get: { loginItemManager.autoStartState.isEnabledOrPending },
                                    set: { newVal in
                                        loginItemManager.setLaunchAtLogin(newVal)
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .tint(AppTheme.brand)
                            }

                            if loginItemManager.autoStartState == .requiresSystemApproval {
                                HStack {
                                    Text("macOS 需要你在「登录项」中确认允许后台驻留")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(AppTheme.ochre)
                                    Spacer()
                                    Button("前往批准") {
                                        loginItemManager.openSystemLoginItemsSettings()
                                    }
                                    .buttonStyle(SubtleSecondaryButtonStyle())
                                }
                                .padding(10)
                                .background(AppTheme.ochre.opacity(0.09))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(AppTheme.ochre.opacity(0.20), lineWidth: 1)
                                }
                            }

                            if let err = loginItemManager.lastErrorMessage {
                                Text(err)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(AppTheme.ochre)
                            }

                            HStack {
                                Button("打开系统「登录项与扩展」设置...") {
                                    loginItemManager.openSystemLoginItemsSettings()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.brand)
                                Spacer()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .elevatedCard(padding: 16, cornerRadius: 14)

                        // 右卡：菜单栏静默与程序坞策略
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(AppTheme.brandSecondary.opacity(0.12))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: "menubar.dock.rectangle")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(AppTheme.brandSecondary)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("菜单栏静默守护与窗口行为")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("点开右上角图标即看磁盘仪表盘，卸载拖入自动唤醒")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                            }

                            Rectangle()
                                .fill(AppTheme.dividerLine)
                                .frame(height: 1)

                            Toggle("启动时静默驻留右上角菜单栏（不自动弹出主窗口）", isOn: $loginItemManager.startSilentlyInMenuBar)
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppTheme.textPrimary)
                                .tint(AppTheme.brand)

                            Toggle("关闭主窗口后自动隐藏程序坞（Dock）图标", isOn: $loginItemManager.hideDockWhenWindowClosed)
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppTheme.textPrimary)
                                .tint(AppTheme.brand)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .elevatedCard(padding: 16, cornerRadius: 14)
                    }

                    // 捕获到的废纸篓应用动态列表
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("废纸篓应用残留捕获记录", systemImage: "sparkles.tv")
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                        }

                        if watcher.recentDetections.isEmpty {
                            VStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(AppTheme.sage.opacity(0.11))
                                        .frame(width: 56, height: 56)
                                    Image(systemName: "checkmark.shield.fill")
                                        .font(.system(size: 26))
                                        .foregroundStyle(AppTheme.sage)
                                }
                                Text("正在静默守护 ~/.Trash")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("你可以随时把不需要的应用拖进废纸篓测试自动弹窗，或点击下方按钮排查废纸篓里现存的旧应用。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 480)

                                Button("立即检查废纸篓里是否有未清干净的应用") {
                                    viewModel.isManualTrashScanning = true
                                    Task {
                                        _ = await watcher.scanExistingAppsInTrashNow()
                                        viewModel.isManualTrashScanning = false
                                    }
                                }
                                .buttonStyle(BrandPrimaryButtonStyle())
                                .padding(.top, 4)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                            .elevatedCard(padding: 20, cornerRadius: 14)
                        } else {
                            VStack(spacing: 10) {
                                ForEach(watcher.recentDetections) { event in
                                    HStack(spacing: 14) {
                                        Image(nsImage: event.trashedApp.icon)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .frame(width: 44, height: 44)

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(event.trashedApp.displayName)
                                                .font(.system(size: 14, weight: .bold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                            Text("检测到 \(event.leftovers.count) 项关联遗留数据  ·  共占用 \(ByteFormatter.string(from: event.totalLeftoverBytes))")
                                                .font(.system(size: 12))
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }

                                        Spacer()

                                        Button("查看并清理残留") {
                                            watcher.activeAlertEvent = event
                                        }
                                        .buttonStyle(BrandPrimaryButtonStyle())
                                    }
                                    .elevatedCard(padding: 14, cornerRadius: 12)
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
        }
        .background(AppTheme.canvasBackground)
        .onAppear {
            memoryMonitor.beginActiveObservation()
            cpuMonitor.beginActiveObservation()
            diskMonitor.refreshAsync()
            loginItemManager.refreshStatus()
        }
        .onDisappear {
            memoryMonitor.endActiveObservation()
            cpuMonitor.endActiveObservation()
        }
    }

    private var loginBadgeTone: SemanticTone {
        switch loginItemManager.autoStartState {
        case .enabled: return .emerald
        case .requiresSystemApproval: return .amber
        case .disabled, .unavailableNotInApplications: return .slate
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

/// 当应用被拖入废纸篓时自动弹出的高颜值残留清理确认抽屉
struct TrashAlertSheetView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var watcher: TrashWatcher

    init(viewModel: AppViewModel, initialEvent: TrashAppDetectionEvent) {
        self.viewModel = viewModel
        self.watcher = viewModel.trashWatcher
    }

    var body: some View {
        if let event = watcher.activeAlertEvent {
            let selectedBytes = event.leftovers.filter(\.isSelected).reduce(Int64(0)) { $0 + $1.sizeBytes }
            let selectedCount = event.leftovers.filter(\.isSelected).count

            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Image(nsImage: event.trashedApp.icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 54, height: 54)
                        .shadow(color: .black.opacity(0.10), radius: 5, y: 2)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("检测到「\(event.trashedApp.displayName)」已移入废纸篓")
                            .font(.system(size: 17.5, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("还发现以下 \(event.leftovers.count) 项散落在系统中的关联残留，是否一并移入废纸篓？")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(ByteFormatter.string(from: selectedBytes))
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.brand)
                        Text("已选 \(selectedCount) 项")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(20)
                .background(AppTheme.headerFooterSurface)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(AppTheme.dividerLine)
                        .frame(height: 1)
                }

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(event.leftovers.indices, id: \.self) { idx in
                            LeftoverRowView(item: event.leftovers[idx]) {
                                watcher.activeAlertEvent?.leftovers[idx].isSelected.toggle()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            if idx < event.leftovers.count - 1 {
                                Rectangle()
                                    .fill(AppTheme.dividerLine)
                                    .frame(height: 1)
                                    .padding(.leading, 50)
                            }
                        }
                    }
                    .elevatedCard(padding: 0, cornerRadius: 12)
                    .padding(18)
                }
                .background(AppTheme.canvasBackground)

                HStack {
                    Button("暂时保留配置（忽略）") {
                        watcher.activeAlertEvent = nil
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)

                    Spacer()

                    Button {
                        Task {
                            await viewModel.executeTrashEventCleanup(event)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text("一并移入废纸篓 (\(selectedCount) 项 · \(ByteFormatter.string(from: selectedBytes)))")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle(isDestructive: true))
                    .disabled(selectedCount == 0 || viewModel.isExecutingCleanup)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(AppTheme.headerFooterSurface)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(AppTheme.dividerLine)
                        .frame(height: 1)
                }
            }
            .frame(width: 720, height: 520)
        }
    }
}
