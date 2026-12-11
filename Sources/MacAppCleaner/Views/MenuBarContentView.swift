import SwiftUI
import AppKit

/// 右上角菜单栏精炼控制中心面板（磁盘 + 内存/CPU 双览联动切换 + 独立偏好设置页，全程零 @State 宏）
struct MenuBarContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var loginItemManager: LoginItemManager
    @ObservedObject private var watcher: TrashWatcher
    @ObservedObject private var diskMonitor: DiskSpaceMonitor
    @ObservedObject private var memoryMonitor: MemoryPressureMonitor
    @ObservedObject private var cpuMonitor: CPUUsageMonitor
    @ObservedObject private var updateChecker = AppUpdateChecker.shared
    @StateObject private var uiState = MenuBarUIState()

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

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
        let memSnap = memoryMonitor.snapshot
        let cpuSnap = cpuMonitor.snapshot

        let isMemoryListExpanded = uiState.shouldExpandTopProcesses(
            for: .memory,
            isPressureElevated: memSnap.pressureLevel != .normal,
            hasPendingAction: memoryMonitor.pendingConfirmation != nil
        )
        let isCPUListExpanded = uiState.shouldExpandTopProcesses(
            for: .cpu,
            isPressureElevated: cpuSnap.loadLevel != .normal,
            hasPendingAction: cpuMonitor.pendingQuitConsumer != nil
        )
        let overallHealth = MenuBarOverallHealth.evaluate(
            diskHealth: health,
            isBelowDiskThreshold: diskMonitor.isBelowAlertThreshold,
            memoryPressure: memSnap.pressureLevel,
            cpuLoad: cpuSnap.loadLevel
        )

        let layoutSignature = [
            uiState.showSettings ? "S" : "M",
            uiState.metricTab == .memory ? "MEM" : "CPU",
            isMemoryListExpanded ? "ME1" : "ME0",
            isCPUListExpanded ? "CE1" : "CE0",
            diskMonitor.isBelowAlertThreshold ? "1" : "0",
            memoryMonitor.optimizationPlan != nil ? "1" : "0",
            memoryMonitor.pendingConfirmation != nil ? "1" : "0",
            memoryMonitor.isPurgingFileCache ? "1" : "0",
            memoryMonitor.lastQuitFeedback != nil ? "1" : "0",
            "\(memSnap.topConsumers.count)",
            cpuMonitor.optimizationAdvice != nil ? "1" : "0",
            cpuMonitor.pendingQuitConsumer != nil ? "1" : "0",
            cpuMonitor.lastQuitFeedback != nil ? "1" : "0",
            "\(cpuSnap.topConsumers.count)",
            loginItemManager.autoStartState == .requiresSystemApproval ? "1" : "0",
            updateChecker.isUpdating ? "U1" : "U0",
            updateChecker.isReadyToRestart ? "R1" : "R0",
            updateChecker.availableUpdate != nil ? "A1" : "A0",
            updateChecker.lastStatusText != nil ? "L1" : "L0"
        ].joined(separator: "|")

        VStack(alignment: .leading, spacing: 9) {
            // 1. 顶部品牌标识与操作栏（综合健康胶囊 + 刷新 + 偏好设置切页）
            headerBar(overallHealth: overallHealth)

            if uiState.showSettings {
                settingsPageCard
            } else {
                // 2. 紧凑启动盘容量卡片
                compactDiskCard(snap: snap, health: health)

                // 3. 内存 + CPU 并排双览 + 当前聚焦项明细（同一时间仅展开一组列表与防丢数据确认抽屉）
                unifiedPerformanceCard(memSnap: memSnap, cpuSnap: cpuSnap)

                // 4. 单行 4 列高频快捷入口磁贴
                quickActionStrip
            }

            // 5. 底部主控制台与退出栏
            bottomFooterBar
        }
        .padding(12)
        .frame(width: 358, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            MenuBarWindowAutoSizer(layoutSignature: layoutSignature)
        )
        .frame(width: 358, alignment: .top)
        .background(.ultraThinMaterial)
        .background(AppTheme.canvasBackground.opacity(0.78))
        .transaction { txn in
            // 禁止 SwiftUI 自身逐帧插值外层高度，将高度伸缩权 100% 交给 MenuBarWindowAutoSizer 单次 AppKit 动画，彻底消除双重动画互搏抖动
            txn.animation = nil
        }
        .onAppear {
            uiState.resetTransientState()
            memoryMonitor.beginActiveObservation()
            cpuMonitor.beginActiveObservation()
            diskMonitor.refreshAsync()
            memoryMonitor.refreshAsync(includeTopProcesses: true)
            cpuMonitor.refreshAsync(includeTopProcesses: true)
            loginItemManager.refreshStatus()

            // 智能默认聚焦：内存偏高优先看内存，其次 CPU 偏高看 CPU
            if memoryMonitor.snapshot.pressureLevel != .normal {
                uiState.metricTab = .memory
            } else if cpuMonitor.snapshot.loadLevel != .normal {
                uiState.metricTab = .cpu
            }
        }
        .onDisappear {
            uiState.resetTransientState()
            memoryMonitor.endActiveObservation()
            cpuMonitor.endActiveObservation()
            memoryMonitor.cancelPendingConfirmation()
            cpuMonitor.cancelPendingQuitConfirmation()
        }
    }

    // MARK: - 1. 顶部品牌与切页栏

    private func headerBar(overallHealth: MenuBarOverallHealth) -> some View {
        HStack(spacing: 8) {
            BrandAppIconMark(size: 24)

            VStack(alignment: .leading, spacing: 0.5) {
                Text(uiState.showSettings ? "菜单栏与守护设置" : "MacAppCleaner")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(
                    uiState.showSettings
                        ? "自定义状态栏指标与开机守护"
                        : (uiState.justRefreshedNotice
                            ? "刚刚已刷新磁盘、内存与 CPU 指标"
                            : (watcher.isMonitoring ? "磁盘、内存与 CPU 实时守护中" : "废纸篓监听已暂停"))
                )
                    .font(.system(size: 11, weight: uiState.justRefreshedNotice ? .medium : .regular))
                    .foregroundStyle(uiState.justRefreshedNotice ? AppTheme.sage : AppTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if uiState.showSettings {
                Button {
                    uiState.showSettings = false
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("返回")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4)
                    .foregroundStyle(AppTheme.brand)
                    .background(AppTheme.brand.opacity(0.11))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                StatusTagPill(
                    text: overallHealth.badgeText,
                    icon: overallHealth.icon,
                    tone: overallHealth.tone
                )

                Button {
                    uiState.triggerManualRefreshFeedback()
                    diskMonitor.refreshAsync()
                    memoryMonitor.refreshAsync(includeTopProcesses: true)
                    cpuMonitor.refreshAsync(includeTopProcesses: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle((diskMonitor.isRefreshing || memoryMonitor.isRefreshing || cpuMonitor.isRefreshing || uiState.justRefreshedNotice) ? AppTheme.brand : AppTheme.textSecondary)
                        .rotationEffect(.degrees(uiState.refreshSpinTurns * 360))
                        .animation(.easeOut(duration: 0.45), value: uiState.refreshSpinTurns)
                        .frame(width: 24, height: 24)
                        .background(AppTheme.subtleFill)
                        .clipShape(Circle())
                        .interactiveHover(cornerRadius: 12, hoverFill: AppTheme.brand.opacity(0.12), hoverBorder: AppTheme.brand.opacity(0.24))
                }
                .buttonStyle(.plain)
                .help("立即刷新磁盘、内存与 CPU 指标")
                .accessibilityLabel("立即刷新磁盘、内存与 CPU 指标")

                Button {
                    memoryMonitor.cancelPendingConfirmation()
                    cpuMonitor.cancelPendingQuitConfirmation()
                    uiState.showSettings = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(AppTheme.subtleFill)
                            .clipShape(Circle())
                            .interactiveHover(cornerRadius: 12, hoverFill: AppTheme.brand.opacity(0.12), hoverBorder: AppTheme.brand.opacity(0.24))

                        if updateChecker.hasAvailableUpdate {
                            Circle()
                                .fill(updateChecker.isReadyToRestart ? AppTheme.sage : AppTheme.brand)
                                .frame(width: 6.5, height: 6.5)
                                .overlay {
                                    Circle()
                                        .strokeBorder(AppTheme.cardSurface, lineWidth: 1.2)
                                }
                                .offset(x: 1, y: -1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(
                    updateChecker.isReadyToRestart
                        ? "新版本已预下载并验签就绪 · 点击进入设置 1 秒重启更新"
                        : (updateChecker.hasAvailableUpdate
                            ? "发现新版本可用 · 点击进入设置重启更新"
                            : "配置菜单栏显示项、低空间预警线与开机自启")
                )
                .accessibilityLabel("打开菜单栏与守护设置")
            }
        }
    }

    // MARK: - 2. 紧凑启动盘容量卡片

    private func compactDiskCard(snap: DiskCapacitySnapshot, health: DiskHealthLevel) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                DiskUsageRingGauge(
                    usedRatio: snap.usedRatio,
                    healthLevel: health,
                    diameter: 50,
                    lineWidth: 5.5
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: "internaldrive.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                        Text(snap.volumeName)
                            .font(.system(size: 11, weight: .semibold))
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
                                        .font(.system(size: 9))
                                    Text(ByteFormatter.string(from: snap.trashBytes))
                                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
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
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(health == .critical ? AppTheme.danger : (health == .caution ? AppTheme.ochre : AppTheme.textPrimary))
                        Text("可用")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    Text("已用 \(ByteFormatter.string(from: snap.usedBytes)) / 总计 \(ByteFormatter.string(from: snap.totalBytes))")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }
            }

            if diskMonitor.isBelowAlertThreshold {
                HStack(spacing: 5) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.danger)
                    Text("可用空间低于 \(diskMonitor.lowSpaceThreshold.rawValue) GB 预警线，建议执行安全体检。")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.danger)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7.5)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.danger.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            }
        }
        .elevatedCard(padding: 10, cornerRadius: 11)
    }

    // MARK: - 3. 内存 + CPU 并排双览与联动详情卡片

    private func unifiedPerformanceCard(memSnap: SystemMemorySnapshot, cpuSnap: SystemCPUSnapshot) -> some View {
        let isMemoryActive = (uiState.metricTab == .memory)
        return VStack(alignment: .leading, spacing: 8.5) {
            // 上半部：内存 & CPU 并排双微卡（点击切换下方详情）
            HStack(spacing: 7) {
                // 左侧：物理内存概览磁贴
                Button {
                    if uiState.metricTab != .memory {
                        cpuMonitor.cancelPendingQuitConfirmation()
                        uiState.metricTab = .memory
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Image(systemName: "memorychip.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(memoryPressureColor(memSnap.pressureLevel))
                            Text("内存")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer(minLength: 2)
                            Text("\(memSnap.usedPercentageInt)%")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(memoryPressureColor(memSnap.pressureLevel))
                        }

                        MemoryPressureSegmentedBar(snapshot: memSnap, height: 5)

                        HStack(spacing: 3) {
                            Text("\(ByteFormatter.compactDiskString(from: memSnap.usedBytes))/\(ByteFormatter.compactDiskString(from: memSnap.totalBytes))")
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textTertiary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(memSnap.pressureLevel.badgeText)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(memoryPressureColor(memSnap.pressureLevel))
                                .lineLimit(1)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isMemoryActive ? AppTheme.selectedCardSurface : AppTheme.subtleFill.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .strokeBorder(
                                isMemoryActive ? AppTheme.brand.opacity(0.48) : AppTheme.borderSubtle,
                                lineWidth: isMemoryActive ? 1.3 : 0.8
                            )
                    }
                    .interactiveHover(
                        cornerRadius: 8.5,
                        hoverFill: AppTheme.subtleFill.opacity(0.75),
                        hoverBorder: AppTheme.brand.opacity(0.24),
                        isEnabled: !isMemoryActive
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                }
                .buttonStyle(.plain)

                // 右侧：CPU 负载概览磁贴
                Button {
                    if uiState.metricTab != .cpu {
                        memoryMonitor.cancelPendingConfirmation()
                        uiState.metricTab = .cpu
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Image(systemName: "cpu.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(cpuLoadColor(cpuSnap.loadLevel))
                            Text("CPU")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer(minLength: 2)
                            Text("\(cpuSnap.totalPercentageInt)%")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(cpuLoadColor(cpuSnap.loadLevel))
                        }

                        CPULoadSegmentedBar(snapshot: cpuSnap, height: 5)

                        HStack(spacing: 3) {
                            Text("\(cpuSnap.logicalCoreCount)核 · 负载\(String(format: "%.1f", cpuSnap.loadAverage1m))")
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textTertiary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(cpuSnap.loadLevel.badgeText)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(cpuLoadColor(cpuSnap.loadLevel))
                                .lineLimit(1)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(!isMemoryActive ? AppTheme.selectedCardSurface : AppTheme.subtleFill.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .strokeBorder(
                                !isMemoryActive ? AppTheme.brand.opacity(0.42) : AppTheme.borderSubtle,
                                lineWidth: !isMemoryActive ? 1.2 : 0.8
                            )
                    }
                    .interactiveHover(
                        cornerRadius: 8.5,
                        hoverFill: AppTheme.subtleFill.opacity(0.75),
                        hoverBorder: AppTheme.brand.opacity(0.24),
                        isEnabled: isMemoryActive
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            // 下半部：当前选中指标的明细、优化建议、二次确认抽屉与 Top 3 应用
            if isMemoryActive {
                memoryDetailBody(memSnap: memSnap)
            } else {
                cpuDetailBody(cpuSnap: cpuSnap)
            }
        }
        .elevatedCard(padding: 10, cornerRadius: 11)
    }

    @ViewBuilder
    private func memoryDetailBody(memSnap: SystemMemorySnapshot) -> some View {
        HStack(spacing: 9) {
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

        if let plan = memoryMonitor.optimizationPlan {
            MemoryOptimizationAdviceBanner(
                plan: plan,
                isBusy: memoryMonitor.isBusy,
                onSelectAppsToQuit: {
                    memoryMonitor.requestBatchQuitSelection()
                },
                onRequestPurgeCache: {
                    memoryMonitor.requestPurgeFileCacheConfirmation()
                },
                onOpenSmartCare: {
                    jumpToMainSection(.smartCare) {
                        await viewModel.runSmartCareScan()
                    }
                }
            )
        }

        if let pending = memoryMonitor.pendingConfirmation {
            MemoryCleanupConfirmationPanel(
                confirmation: pending,
                topConsumers: memSnap.topConsumers,
                isBusy: memoryMonitor.isBusy,
                onToggleBatchApp: { appID in
                    memoryMonitor.toggleBatchSelection(appID: appID)
                },
                onBringToFront: { consumer in
                    memoryMonitor.bringAppToFrontForCheck(consumer)
                },
                onCancel: {
                    memoryMonitor.cancelPendingConfirmation()
                },
                onConfirm: {
                    memoryMonitor.confirmAndExecutePendingCleanup()
                }
            )
        }

        if memoryMonitor.isPurgingFileCache {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在安全释放系统文件缓存（不会关闭任何应用）...")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.brand)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.brand.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }

        if !memSnap.topConsumers.isEmpty {
            let isPressureElevated = (memSnap.pressureLevel != .normal)
            let isExpanded = uiState.shouldExpandTopProcesses(
                for: .memory,
                isPressureElevated: isPressureElevated,
                hasPendingAction: memoryMonitor.pendingConfirmation != nil
            )

            processFoldHeaderRow(
                title: "内存占用 Top \(memSnap.topConsumers.count)",
                summary: isExpanded ? nil : (memSnap.topConsumers.first.map { "\($0.name) \(ByteFormatter.string(from: $0.footprintBytes))" }),
                isExpanded: isExpanded,
                canCollapse: !isPressureElevated && memoryMonitor.pendingConfirmation == nil
            ) {
                uiState.toggleManualExpansion(for: .memory)
            }

            if isExpanded {
                VStack(spacing: 5) {
                    ForEach(memSnap.topConsumers) { appItem in
                        let isQuitting = (memoryMonitor.quittingAppID == appItem.id)
                        let isPendingThisApp: Bool = {
                            if case .singleApp(let pendingApp) = memoryMonitor.pendingConfirmation {
                                return pendingApp.id == appItem.id
                            }
                            return false
                        }()

                        HStack(spacing: 7) {
                            Image(nsImage: appItem.icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 18, height: 18)

                            Text(appItem.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)

                            if appItem.processCount > 1 {
                                Text("×\(appItem.processCount)")
                                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }

                            Spacer(minLength: 4)

                            Text(ByteFormatter.string(from: appItem.footprintBytes))
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)

                            Button {
                                if isPendingThisApp {
                                    memoryMonitor.cancelPendingConfirmation()
                                } else {
                                    memoryMonitor.requestSingleAppQuitConfirmation(appItem)
                                }
                            } label: {
                                if isQuitting {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .frame(width: 34, height: 19)
                                } else {
                                    Text(isPendingThisApp ? "待确认" : "退出")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(isPendingThisApp ? AppTheme.ochre : AppTheme.brand)
                                        .background((isPendingThisApp ? AppTheme.ochre : AppTheme.brand).opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(memoryMonitor.isBusy)
                            .help("点击后先展开防丢数据二次确认，确认后才温和退出")
                        }
                    }
                }
            }
        }

        if let feedback = memoryMonitor.lastQuitFeedback {
            Text(feedback)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(memoryMonitor.lastFeedbackIsWarning ? AppTheme.ochre : AppTheme.sage)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private func cpuDetailBody(cpuSnap: SystemCPUSnapshot) -> some View {
        HStack(spacing: 9) {
            MemoryLegendDot(color: cpuLoadColor(cpuSnap.loadLevel), text: "用户 \(cpuSnap.userPercentageInt)%")
            MemoryLegendDot(color: AppTheme.brand, text: "系统 \(cpuSnap.systemPercentageInt)%")
            Spacer(minLength: 0)
            Text(cpuSnap.chipName)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
        }

        if let advice = cpuMonitor.optimizationAdvice {
            let tint = advice.loadLevel == .high ? AppTheme.danger : AppTheme.ochre
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(advice.headline)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }
                Text(advice.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 1)
            }
        }

        if let pendingCPUApp = cpuMonitor.pendingQuitConsumer {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.shield.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.ochre)
                    Text("确认温和退出「\(pendingCPUApp.name)」？")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                }

                Text("当前占用 CPU \(pendingCPUApp.formattedPercent)。退出前请确认没有进行中的编译、渲染或未保存文档；仅发送温和退出信号，绝不强制结束进程。")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Button {
                        cpuMonitor.bringAppToFrontForCheck(pendingCPUApp)
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("先切去看看")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3.5)
                        .foregroundStyle(AppTheme.brand)
                        .background(AppTheme.brand.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)

                    Button("取消") {
                        cpuMonitor.cancelPendingQuitConfirmation()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(AppTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    Button("确认退出") {
                        cpuMonitor.confirmAndExecutePendingQuit()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(AppTheme.ochre)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .disabled(cpuMonitor.quittingAppID != nil)
                }
            }
            .padding(8.5)
            .background(AppTheme.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(AppTheme.ochre.opacity(0.42), lineWidth: 1.2)
            }
        }

        Rectangle()
            .fill(AppTheme.dividerLine)
            .frame(height: 1)

        if cpuSnap.topConsumers.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppTheme.sage)
                Text("当前无高耗 CPU 的第三方前台应用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.vertical, 2)
        } else {
            let isLoadElevated = (cpuSnap.loadLevel != .normal)
            let isExpanded = uiState.shouldExpandTopProcesses(
                for: .cpu,
                isPressureElevated: isLoadElevated,
                hasPendingAction: cpuMonitor.pendingQuitConsumer != nil
            )

            processFoldHeaderRow(
                title: "活跃进程 Top \(cpuSnap.topConsumers.count)",
                summary: isExpanded ? nil : (cpuSnap.topConsumers.first.map { "\($0.name) \($0.formattedPercent)" }),
                isExpanded: isExpanded,
                canCollapse: !isLoadElevated && cpuMonitor.pendingQuitConsumer == nil
            ) {
                uiState.toggleManualExpansion(for: .cpu)
            }

            if isExpanded {
                VStack(spacing: 5) {
                    ForEach(cpuSnap.topConsumers) { appItem in
                        let isQuitting = (cpuMonitor.quittingAppID == appItem.id)
                        let isPending = (cpuMonitor.pendingQuitConsumer?.id == appItem.id)
                        HStack(spacing: 7) {
                            Image(nsImage: appItem.icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 18, height: 18)

                            Text(appItem.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)

                            if appItem.processCount > 1 {
                                Text("×\(appItem.processCount)")
                                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }

                            Spacer(minLength: 4)

                            Text(appItem.formattedPercent)
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(appItem.cpuPercent >= 50 ? AppTheme.ochre : AppTheme.textSecondary)

                            Button {
                                if isPending {
                                    cpuMonitor.cancelPendingQuitConfirmation()
                                } else {
                                    cpuMonitor.requestGentleQuitConfirmation(appItem)
                                }
                            } label: {
                                if isQuitting {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .frame(width: 34, height: 19)
                                } else {
                                    Text(isPending ? "待确认" : "退出")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(isPending ? AppTheme.ochre : AppTheme.brand)
                                        .background((isPending ? AppTheme.ochre : AppTheme.brand).opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(cpuMonitor.quittingAppID != nil)
                            .help("点击后先展开防丢数据二次确认，确认后才温和退出")
                        }
                    }
                }
            }
        }

        if let feedback = cpuMonitor.lastQuitFeedback {
            Text(feedback)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(cpuMonitor.lastFeedbackIsWarning ? AppTheme.ochre : AppTheme.sage)
                .lineLimit(2)
        }
    }

    // MARK: - 4. 单行 4 列紧凑快捷入口条

    private var quickActionStrip: some View {
        HStack(spacing: 6) {
            MenuBarMiniActionTile(
                icon: "bolt.heart.fill",
                title: "安全体检",
                tint: AppTheme.sage,
                tooltip: "零风险释放纯缓存"
            ) {
                jumpToMainSection(.smartCare) {
                    await viewModel.runSmartCareScan()
                }
            }

            MenuBarMiniActionTile(
                icon: "square.grid.2x2.fill",
                title: "连根卸载",
                tint: AppTheme.brandSecondary,
                tooltip: "应用本体 + 残留同清"
            ) {
                jumpToMainSection(.uninstaller) {
                    if viewModel.installedApps.isEmpty {
                        await viewModel.loadInstalledApps()
                    }
                }
            }

            MenuBarMiniActionTile(
                icon: "chart.pie.fill",
                title: "空间透视",
                tint: AppTheme.brand,
                tooltip: "逐层定位大文件夹"
            ) {
                jumpToMainSection(.spaceLens) {
                    if viewModel.spaceLensStore.rootNode == nil {
                        await viewModel.runSpaceLensScan()
                    }
                }
            }

            MenuBarMiniActionTile(
                icon: "cross.case.fill",
                title: "急救工具",
                tint: AppTheme.ochre,
                tooltip: "释放本地快照与系统修复"
            ) {
                jumpToMainSection(.systemToolbox) {
                    await viewModel.scanLocalTimeMachineSnapshots()
                }
            }
        }
    }

    // MARK: - 独立菜单栏偏好设置子页（自适应紧凑双卡 + 状态栏实时预览）

    private var menuBarLivePreviewText: String {
        var parts: [String] = []
        if diskMonitor.showAvailableInMenuBar, diskMonitor.snapshot.totalBytes > 0 {
            parts.append(diskMonitor.snapshot.compactAvailableText)
        }
        if memoryMonitor.showMemoryPercentInMenuBar, memoryMonitor.snapshot.totalBytes > 0 {
            parts.append("内存\(memoryMonitor.snapshot.usedPercentageInt)%")
        }
        if cpuMonitor.showCPUPercentInMenuBar {
            parts.append("CPU \(cpuMonitor.snapshot.totalPercentageInt)%")
        }
        return parts.isEmpty ? "仅图标" : parts.joined(separator: " · ")
    }

    private var settingsPageCard: some View {
        VStack(alignment: .leading, spacing: 8.5) {
            // 卡片 A：状态栏实时指标开关 + 所见即所得预览胶囊
            VStack(alignment: .leading, spacing: 7.5) {
                HStack(spacing: 6) {
                    Text("状态栏显示指标")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        Image(nsImage: BrandMenuBarIconFactory.templateImage(for: .active))
                            .resizable()
                            .frame(width: 12, height: 12)
                            .foregroundStyle(AppTheme.brand)
                        Text(menuBarLivePreviewText)
                            .font(.system(size: 9.8, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3)
                    .background(AppTheme.subtleFill)
                    .clipShape(Capsule())
                }

                MenuBarCompactSwitchRow(
                    icon: "internaldrive.fill",
                    iconTint: AppTheme.brand,
                    title: "磁盘剩余容量",
                    isOn: $diskMonitor.showAvailableInMenuBar
                )

                MenuBarCompactSwitchRow(
                    icon: "memorychip.fill",
                    iconTint: AppTheme.sage,
                    title: "物理内存占用 %",
                    isOn: $memoryMonitor.showMemoryPercentInMenuBar
                )

                MenuBarCompactSwitchRow(
                    icon: "cpu.fill",
                    iconTint: AppTheme.brandSecondary,
                    title: "CPU 实时负载 %",
                    isOn: $cpuMonitor.showCPUPercentInMenuBar
                )
            }
            .elevatedCard(padding: 10.5, cornerRadius: 11)

            // 卡片 B：空间预警线与后台守护
            VStack(alignment: .leading, spacing: 7.5) {
                Text("空间预警与后台守护")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)

                HStack(spacing: 7) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.ochre)
                        .frame(width: 20, height: 20)
                        .background(AppTheme.ochre.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))

                    Text("低空间提醒线")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Picker("", selection: $diskMonitor.lowSpaceThreshold) {
                        ForEach(LowSpaceThreshold.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 142)
                }

                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)

                MenuBarCompactSwitchRow(
                    icon: "trash.fill",
                    iconTint: AppTheme.ochre,
                    title: "废纸篓拖入应用自动清残留",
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
                    icon: "power",
                    iconTint: AppTheme.brand,
                    title: "开机自动静默驻留菜单栏",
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
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(AppTheme.ochre)
                        .background(AppTheme.ochre.opacity(0.09))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)

                MenuBarCompactSwitchRow(
                    icon: "sparkles.tv.fill",
                    iconTint: AppTheme.brand,
                    title: "自动下载更新（手动点击重启）",
                    isOn: $updateChecker.autoCheckEnabled
                )

                HStack(spacing: 7) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(updateChecker.isReadyToRestart ? AppTheme.sage : AppTheme.brand)
                        .frame(width: 20, height: 20)
                        .background((updateChecker.isReadyToRestart ? AppTheme.sage : AppTheme.brand).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 5) {
                            Text("版本 \(updateChecker.formattedVersionLabel)")
                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)

                            Text(updateChecker.signingStatus.badgeText)
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .foregroundStyle(updateChecker.signingStatus.isPersistent ? AppTheme.sage : AppTheme.ochre)
                                .background((updateChecker.signingStatus.isPersistent ? AppTheme.sage : AppTheme.ochre).opacity(0.12))
                                .clipShape(Capsule())
                                .help(updateChecker.signingStatus.tooltip)
                        }
                        if let stage = updateChecker.updateStageText {
                            Text(stage)
                                .font(.system(size: 10))
                                .foregroundStyle(
                                    updateChecker.isReadyToRestart
                                        ? AppTheme.sage
                                        : (updateChecker.hasAvailableUpdate || updateChecker.isUpdating ? AppTheme.brand : AppTheme.textTertiary)
                                )
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    switch updateChecker.status {
                    case .readyToRestart(let release):
                        Button {
                            dismiss()
                            updateChecker.applyStagedUpdateAndRestart()
                        } label: {
                            Text("立即重启 v\(release.version)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 4)
                                .foregroundStyle(.white)
                                .background(AppTheme.sage)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    case .available(let release):
                        Button {
                            updateChecker.applyStagedUpdateOrDownload(release)
                        } label: {
                            Text("下载更新 v\(release.version)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 4)
                                .foregroundStyle(.white)
                                .background(AppTheme.brand)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    case .downloading(_, let progress, _):
                        Text("下载 \(Int((progress * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .foregroundStyle(AppTheme.brand)
                            .background(AppTheme.brand.opacity(0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    case .verifying:
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("校验中")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .foregroundStyle(AppTheme.brand)
                        .background(AppTheme.brand.opacity(0.11))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    case .installing:
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("重启中")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .foregroundStyle(AppTheme.brand)
                        .background(AppTheme.brand.opacity(0.11))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    case .upToDate:
                        Text("已是最新")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .foregroundStyle(AppTheme.sage)
                            .background(AppTheme.sage.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 4)
                                .foregroundStyle(AppTheme.ochre)
                                .background(AppTheme.ochre.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    case .idle, .checking:
                        Button {
                            updateChecker.checkForUpdatesManually()
                        } label: {
                            HStack(spacing: 4) {
                                if updateChecker.isChecking {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                                Text(updateChecker.isChecking ? "检查中" : "检查更新")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .foregroundStyle(AppTheme.brand)
                            .background(AppTheme.brand.opacity(0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(updateChecker.isChecking)
                    }
                }

                if updateChecker.isUpdating || updateChecker.isPreDownloading {
                    ProgressView(value: updateChecker.downloadProgress)
                        .progressViewStyle(.linear)
                        .tint(AppTheme.brand)
                }
            }
            .elevatedCard(padding: 10.5, cornerRadius: 11)
        }
    }

    // MARK: - 5. 底部操作栏

    private var bottomFooterBar: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
                openWindow(id: "main-window")
                AppDelegate.shared?.showMainConsoleWindow()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("打开主控制台")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(BrandPrimaryButtonStyle())

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 10, weight: .semibold))
                    Text("退出驻留")
                }
                .padding(.horizontal, 2)
            }
            .buttonStyle(SubtleSecondaryButtonStyle())
            .keyboardShortcut("q")
            .help("彻底退出 MacAppCleaner（将停止后台废纸篓监听）")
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

    private func memoryPressureColor(_ level: MemoryPressureLevel) -> Color {
        switch level {
        case .normal:   return AppTheme.sage
        case .warning:  return AppTheme.ochre
        case .critical: return AppTheme.danger
        }
    }

    private func cpuLoadColor(_ level: CPULoadLevel) -> Color {
        switch level {
        case .normal:   return AppTheme.sage
        case .elevated: return AppTheme.ochre
        case .high:     return AppTheme.danger
        }
    }

    /// 压力感知进程明细折叠/展开抽屉条：正常负载时一行槽位化收起，高负载自动展开
    private func processFoldHeaderRow(
        title: String,
        summary: String?,
        isExpanded: Bool,
        canCollapse: Bool,
        onToggle: @escaping () -> Void
    ) -> some View {
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)

                if let summary, !summary.isEmpty {
                    Text("· \(summary)")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if canCollapse {
                    HStack(spacing: 3) {
                        Text(isExpanded ? "收起" : "展开")
                            .font(.system(size: 10, weight: .semibold))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(AppTheme.brand)
                } else {
                    Text("高负载自动展开")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(AppTheme.ochre)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AppTheme.subtleFill.opacity(0.48))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(AppTheme.borderSubtle, lineWidth: 0.8)
            }
            .interactiveHover(
                cornerRadius: 7,
                hoverFill: AppTheme.subtleFill.opacity(0.85),
                hoverBorder: AppTheme.brand.opacity(0.24),
                isEnabled: canCollapse
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canCollapse)
    }
}
