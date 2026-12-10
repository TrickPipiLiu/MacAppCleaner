import SwiftUI
import AppKit

/// 新手默认首页：「一键安全体检」总览工作台（100% 纯安全缓存域，零风险、零提权弹窗、全部进废纸篓可一键放回）
struct SmartCareView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var diskMonitor: DiskSpaceMonitor
    @ObservedObject private var historyStore: CleanupHistoryStore

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.diskMonitor = viewModel.diskMonitor
        self.historyStore = viewModel.historyStore
    }

    var body: some View {
        let snap = diskMonitor.snapshot
        let health = diskMonitor.currentHealthLevel
        let report = viewModel.smartCareReport
        let selectedBytes = report?.selectedBytes ?? 0
        let selectedCount = report?.selectedItemCount ?? 0

        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "bolt.heart.fill",
                iconTone: .emerald,
                title: "一键安全体检",
                subtitle: "并发巡检 5 大纯安全缓存域 · 零风险可还原"
            ) {
                HStack(spacing: 10) {
                    Button {
                        PermissionManager.openTrashInFinder()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(snap.trashBytes > 0 ? "废纸篓 (\(ByteFormatter.string(from: snap.trashBytes)))" : "打开废纸篓")
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Button {
                        Task {
                            await viewModel.runSmartCareScan()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(viewModel.isScanningSmartCare ? "正在全盘体检..." : "重新体检")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(viewModel.isScanningSmartCare || viewModel.isExecutingCleanup)
                }
            }

            if viewModel.isScanningSmartCare {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在多核并发巡检 5 大纯安全缓存域...")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                    HStack(spacing: 7) {
                        StatusTagPill(text: "应用缓存", icon: "wand.and.stars", tone: .accent)
                        StatusTagPill(text: "崩溃日志", icon: "doc.text", tone: .ocean)
                        StatusTagPill(text: "开发缓存", icon: "wrench.and.screwdriver", tone: .emerald)
                        StatusTagPill(text: "AI 冗余", icon: "cpu", tone: .violet)
                        StatusTagPill(text: "孤儿残留", icon: "sparkles.rectangle.stack", tone: .amber)
                    }
                    Text("已自动隔离保护聊天记录、浏览器登录态、个人文稿及运行中软件")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                    Button("停止扫描") {
                        viewModel.cancelSmartCareScan()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // 1. 顶部双卡主看板：左卡「本次可放心释放总览」，右卡「本机启动盘实时健康度」
                        HStack(alignment: .top, spacing: 16) {
                            smartCareHeroSummaryCard(report: report)
                            diskLiveOverviewCard(snap: snap, health: health)
                                .frame(width: 310)
                        }

                        // 2. 五大纯安全体检分类卡片列表
                        if let report {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("体检分项明细（点击右侧可跳转查看单文件详情）")
                                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(AppTheme.textPrimary)

                                    Spacer()

                                    Text("扫描耗时 \(report.durationMilliseconds) ms · 共检出 \(report.totalFoundCount) 项纯安全缓存")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(AppTheme.textTertiary)
                                }

                                VStack(spacing: 10) {
                                    ForEach(report.buckets) { bucket in
                                        SmartCareBucketRowCard(
                                            bucket: bucket,
                                            onToggle: {
                                                viewModel.toggleSmartCareBucket(kind: bucket.kind)
                                            },
                                            onInspectDetail: {
                                                jumpToBucketDetail(bucket.kind)
                                            }
                                        )
                                    }
                                }
                            }

                            // 3. 深度空间释放引导卡片（需用户人工判断的进阶项，绝不混入自动勾选！）
                            VStack(alignment: .leading, spacing: 10) {
                                Text("更多进阶空间释放工具（按需手动使用）")
                                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(AppTheme.textPrimary)

                                HStack(spacing: 12) {
                                    SmartCareDeepToolCard(
                                        icon: "square.grid.2x2.fill",
                                        title: "应用连根卸载",
                                        subtitle: "卸载不用的软件并一并扫净残留配置",
                                        tint: AppTheme.brand
                                    ) {
                                        viewModel.selectedSection = .uninstaller
                                    }

                                    SmartCareDeepToolCard(
                                        icon: "chart.pie.fill",
                                        title: "磁盘空间透视雷达",
                                        subtitle: "圆环逐层下钻揪出隐藏的无名大文件夹",
                                        tint: AppTheme.brandSecondary
                                    ) {
                                        viewModel.selectedSection = .spaceLens
                                    }

                                    SmartCareDeepToolCard(
                                        icon: "opticaldiscdrive.fill",
                                        title: report.optionalInstallerCount > 0
                                            ? "残留安装包 (\(ByteFormatter.string(from: report.optionalInstallerBytes)))"
                                            : "大文件与重复去重",
                                        subtitle: report.optionalInstallerCount > 0
                                            ? "下载目录发现 \(report.optionalInstallerCount) 个 .dmg/.pkg 可核对清理"
                                            : "全量 SHA-256 查找冷门大文件与重复副本",
                                        tint: report.optionalInstallerCount > 0 ? AppTheme.ochre : AppTheme.sage
                                    ) {
                                        if report.optionalInstallerCount > 0 {
                                            viewModel.systemJunkKindFilter = .downloadedInstallers
                                            viewModel.selectedSection = .systemJunk
                                        } else {
                                            viewModel.selectedSection = .largeAndDuplicates
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(24)
                }
            }

            if report != nil {
                StickyActionFooter(
                    safetyHint: "仅移入废纸篓 · 随时可一键撤销",
                    selectedCount: selectedCount,
                    selectedBytes: selectedBytes,
                    buttonTitle: viewModel.isExecutingCleanup ? "正在安全清理..." : "一键安全清理",
                    isProcessing: viewModel.isExecutingCleanup,
                    isDestructive: false,
                    buttonIcon: "sparkles"
                ) {
                    Task {
                        await viewModel.executeSmartCareCleanup()
                    }
                }
            }
        }
        .background(AppTheme.canvasBackground)
        .task {
            if !viewModel.hasScannedSmartCareOnce && !viewModel.isScanningSmartCare {
                await viewModel.runSmartCareScan()
            }
        }
    }

    // MARK: - 顶部核心状态卡片

    @ViewBuilder
    private func smartCareHeroSummaryCard(report: SmartCareReport?) -> some View {
        let totalFound = report?.totalFoundBytes ?? 0
        let selectedBytes = report?.selectedBytes ?? 0
        let isClean = (report != nil && totalFound == 0)

        HStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill((isClean ? AppTheme.sage : AppTheme.brand).opacity(0.12))
                    .frame(width: 74, height: 74)
                Image(systemName: isClean ? "checkmark.seal.fill" : "sparkles")
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(isClean ? AppTheme.sage : AppTheme.brand)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(isClean ? "当前 Mac 纯缓存非常干净！" : "本次可 100% 放心释放")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AppTheme.textSecondary)

                    StatusTagPill(
                        text: "零数据风险 · 免输密码",
                        icon: "checkmark.shield.fill",
                        tone: .emerald
                    )
                }

                if isClean {
                    if let lastFreed = viewModel.lastSmartCareFreedBytes, lastFreed > 0 {
                        Text("刚刚已安全移入废纸篓 \(ByteFormatter.string(from: lastFreed))")
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.sage)
                    } else {
                        Text("0 字节冗余纯缓存")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.sage)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ByteFormatter.string(from: selectedBytes))
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.18), value: selectedBytes)
                            .foregroundStyle(AppTheme.brand)

                        if selectedBytes != totalFound {
                            Text("/ 共检出 \(ByteFormatter.string(from: totalFound))")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                    }
                }

                if isClean, let lastFreed = viewModel.lastSmartCareFreedBytes, lastFreed > 0 {
                    Text("确认常用软件运行正常后，清空系统废纸篓即可真正腾出磁盘空间；若需反悔可随时在「清理审计日志」一键放回原处。")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        Button("打开废纸篓") {
                            PermissionManager.openTrashInFinder()
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())

                        Button("查看审计日志") {
                            viewModel.selectedSection = .history
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }
                    .padding(.top, 2)
                } else {
                    Text(isClean
                         ? "无需执行日常缓存清理；如需腾出更大空间，可点击下方「磁盘空间透视雷达」或「应用连根卸载」。"
                         : "已自动跳过正在运行的软件与所有账号配置目录，点击右下角「一键安全清理」即可完成日常维护。")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)
                }

                if historyStore.totalHistoricalFreedBytes > 0 {
                    Button {
                        viewModel.selectedSection = .history
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.sage)
                            Text("累计安全释放 \(ByteFormatter.string(from: historyStore.totalHistoricalFreedBytes)) · 共 \(historyStore.totalHistoricalEntryCount) 项可回溯")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(.top, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("查看历史清理审计记录与一键原位还原")
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
        .elevatedCard(padding: 18, cornerRadius: 14)
    }

    private func diskLiveOverviewCard(snap: DiskCapacitySnapshot, health: DiskHealthLevel) -> some View {
        HStack(spacing: 14) {
            DiskUsageRingGauge(
                usedRatio: snap.usedRatio,
                healthLevel: health,
                diameter: 68,
                lineWidth: 7.5
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(snap.volumeName)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    StatusTagPill(
                        text: health.badgeText,
                        tone: health == .healthy ? .emerald : (health == .caution ? .amber : .crimson)
                    )
                }

                Text("可用 \(ByteFormatter.string(from: snap.availableImportantBytes))")
                    .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textPrimary)

                Text("总计 \(ByteFormatter.string(from: snap.totalBytes)) · 废纸篓 \(ByteFormatter.string(from: snap.trashBytes))")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .frame(minHeight: 112)
        .elevatedCard(padding: 16, cornerRadius: 14)
    }

    private func jumpToBucketDetail(_ kind: SmartCareBucketKind) {
        switch kind {
        case .dailyAppCaches:
            viewModel.systemJunkKindFilter = nil
            viewModel.selectedSection = .systemJunk
        case .crashAndLogs:
            viewModel.systemJunkKindFilter = .crashAndDiagnosticLogs
            viewModel.selectedSection = .systemJunk
        case .devSafeCaches:
            viewModel.devCleanerStore.devSubTab = .globalCaches
            viewModel.selectedSection = .developerCaches
        case .aiRedundantCaches:
            viewModel.devCleanerStore.devSubTab = .aiEditorsAndModels
            viewModel.selectedSection = .developerCaches
        case .orphanSafeRemnants:
            viewModel.selectedSection = .orphans
        }
    }
}

private struct SmartCareBucketRowCard: View {
    let bucket: SmartCareBucket
    let onToggle: () -> Void
    let onInspectDetail: () -> Void

    var body: some View {
        let isEmpty = bucket.items.isEmpty

        HStack(spacing: 14) {
            if isEmpty {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AppTheme.sage.opacity(0.14))
                        .frame(width: 20, height: 20)
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppTheme.sage)
                }
                .frame(width: 24, height: 24)
            } else {
                CheckToggleBox(isChecked: bucket.isSelected, action: onToggle)
            }

            Button(action: onToggle) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill((isEmpty ? AppTheme.sage : AppTheme.brand).opacity(0.11))
                            .frame(width: 36, height: 36)
                        Image(systemName: bucket.kind.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isEmpty ? AppTheme.sage : AppTheme.brand)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(bucket.kind.rawValue)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(AppTheme.textPrimary)

                            if isEmpty {
                                StatusTagPill(text: "非常干净", tone: .emerald)
                            } else {
                                StatusTagPill(text: "\(bucket.itemCount) 项可清理", tone: .accent)
                            }
                        }

                        Text(bucket.kind.noviceSafetyPromise)
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 10)

                    Text(isEmpty ? "0 字节" : ByteFormatter.string(from: bucket.totalBytes))
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isEmpty ? AppTheme.textTertiary : AppTheme.textPrimary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)

            Button(action: onInspectDetail) {
                HStack(spacing: 3) {
                    Text("明细")
                        .font(.system(size: 11.5, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .foregroundStyle(AppTheme.textSecondary)
                .background(AppTheme.subtleFill)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .elevatedCard(padding: 13, cornerRadius: 12)
        .interactiveHover(
            cornerRadius: 12,
            hoverFill: AppTheme.subtleFill.opacity(0.35),
            hoverBorder: AppTheme.brand.opacity(0.24),
            isEnabled: !isEmpty
        )
        .opacity(isEmpty ? 0.78 : 1.0)
    }
}

private struct SmartCareDeepToolCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let tint: Color
    let action: () -> Void
    @StateObject private var hoverState = HoverStateBox()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(tint.opacity(hoverState.isHovered ? 0.20 : 0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(hoverState.isHovered ? tint : AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .elevatedCard(padding: 12, cornerRadius: 12)
            .overlay {
                if hoverState.isHovered {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(tint.opacity(0.38), lineWidth: 1.2)
                }
            }
            .animation(.easeOut(duration: 0.12), value: hoverState.isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoverState.isHovered = inside
        }
    }
}
