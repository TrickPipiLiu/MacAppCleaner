import SwiftUI
import AppKit

/// 第 3 步核心视图：macOS 实用急救工具箱 + Time Machine 本地隐形快照释放（全程零 @State 宏，100% 面向新手防呆说明）
struct SystemToolboxView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var diskMonitor: DiskSpaceMonitor

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.diskMonitor = viewModel.diskMonitor
    }

    private var selectedSnapshotCount: Int {
        viewModel.localTMSnapshots.filter(\.isSelected).count
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "cross.case.fill",
                iconTone: .ocean,
                title: "macOS 实用急救工具箱",
                subtitle: "一键释放 Time Machine 本地隐形快照虚占空间，无损修复右键重复菜单、缩略图空白、DNS 断流与桌面卡顿"
            ) {
                Button {
                    Task {
                        await viewModel.scanLocalTimeMachineSnapshots()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(viewModel.isScanningTMSnapshots ? "检测快照中..." : "刷新本地快照")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(viewModel.isScanningTMSnapshots)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // 第一部分：Time Machine 本地隐形快照与 APFS 弹性空间释放舱
                    timeMachineSnapshotSection

                    // 第二部分：六大零风险 macOS 高频故障一键急救工坊
                    maintenanceCardsGridSection
                }
                .padding(24)
            }
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog(
            "确认释放选中的 \(selectedSnapshotCount) 个本机临时时间机器快照？",
            isPresented: $viewModel.showDeleteTMSnapshotsConfirm,
            titleVisibility: .visible
        ) {
            Button("安全释放本机临时快照（共 \(selectedSnapshotCount) 个）", role: .destructive) {
                Task {
                    await viewModel.executeDeleteSelectedTMSnapshots()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅释放保存在当前 Mac 启动盘上的临时历史快照（用于解决删了大文件但可用容量不涨的问题），100% 不会删除您现有的任何文件，也不会影响外接移动硬盘或 NAS 上的正式备份。")
        }
        .confirmationDialog(
            "智能瘦身启动盘本地快照（最高回收 20 GB）？",
            isPresented: $viewModel.showAutoThinTMSnapshotsConfirm,
            titleVisibility: .visible
        ) {
            Button("开始温和瘦身本地快照") {
                Task {
                    await viewModel.executeAutoThinTMSnapshots()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将调用苹果官方 tmutil thinlocalsnapshots 指令，按时间从旧到新通知 APFS 温和释放临时快照占用的弹性空间，不影响任何当前文件。")
        }
        .confirmationDialog(
            viewModel.pendingToolboxAction?.rawValue ?? "确认执行系统维护操作？",
            isPresented: $viewModel.showToolboxActionConfirm,
            titleVisibility: .visible
        ) {
            if let pending = viewModel.pendingToolboxAction {
                Button(pending.buttonTitle) {
                    Task {
                        await viewModel.confirmPendingToolboxAction()
                    }
                }
            }
            Button("取消", role: .cancel) {
                viewModel.pendingToolboxAction = nil
            }
        } message: {
            if let pending = viewModel.pendingToolboxAction {
                Text("\(pending.noviceSafetyPromise)")
            }
        }
        .task {
            if !viewModel.hasScannedTMSnapshotsOnce {
                await viewModel.scanLocalTimeMachineSnapshots()
            }
        }
    }

    // MARK: - 1. Time Machine 本地隐形快照卡片

    private var timeMachineSnapshotSection: some View {
        let snap = diskMonitor.snapshot
        let count = viewModel.localTMSnapshots.count

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(AppTheme.brand.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: "clock.arrow.2.circlepath")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(AppTheme.brand)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Time Machine 本地隐形快照释放（治好「删了文件空间却不涨」）")
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.textPrimary)

                        StatusTagPill(
                            text: count > 0 ? "检出 \(count) 个本地快照" : "无本地快照积压",
                            tone: count > 0 ? .amber : .emerald
                        )
                    }
                    Text("macOS 会在本机 APFS 磁盘隐形锁住已删文件的历史块；释放本地临时快照可立即拿回物理空间，100% 不碰现有文件与外置备份盘")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()
            }

            // 顶部实时容量对照微卡
            HStack(spacing: 12) {
                SnapshotMetricPillCard(
                    title: "启动盘当前真实可用",
                    value: ByteFormatter.string(from: snap.availableImportantBytes),
                    detail: "含系统可调配容量",
                    icon: "internaldrive.fill",
                    tone: .ocean
                )
                SnapshotMetricPillCard(
                    title: "APFS 可自动清除 / 快照弹性空间",
                    value: ByteFormatter.string(from: snap.purgeableBytes),
                    detail: snap.purgeableBytes >= 2_000_000_000 ? "空间占用较高 · 可通过下方瘦身加速回收" : "处于健康低占用区间",
                    icon: "sparkles.rectangle.stack.fill",
                    tone: snap.purgeableBytes >= 2_000_000_000 ? .amber : .emerald
                )
                SnapshotMetricPillCard(
                    title: "本机临时 .local 快照数",
                    value: "\(count) 个",
                    detail: count > 0 ? "可按需勾选释放或一键智能瘦身" : "当前无需清理",
                    icon: "externaldrive.fill.badge.timemachine",
                    tone: count > 0 ? .accent : .slate
                )
            }

            if viewModel.isScanningTMSnapshots {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在通过 tmutil 只读查询启动盘 APFS 本地快照列表...")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .padding(.vertical, 10)
            } else if viewModel.localTMSnapshots.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(AppTheme.sage)
                    Text("太棒了！当前启动盘没有任何积压的 Time Machine 本地快照。")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()

                    if snap.purgeableBytes >= 2_000_000_000 {
                        Button("请求 APFS 智能瘦身弹性空间") {
                            viewModel.showAutoThinTMSnapshotsConfirm = true
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                        .disabled(viewModel.isRunningTMSnapshotCleanup)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(AppTheme.sage.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                // 快照列表与底部操作条
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.localTMSnapshots.enumerated()), id: \.element.id) { idx, item in
                        HStack(spacing: 12) {
                            CheckToggleBox(isChecked: item.isSelected) {
                                viewModel.toggleTMSnapshotSelection(id: item.id)
                            }

                            Image(systemName: "clock.badge.checkmark")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.brand)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text("本地快照 · \(item.formattedDate)")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    StatusTagPill(text: item.relativeAgeText, tone: .slate)
                                }
                                Text(item.id)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }

                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)

                        if idx < viewModel.localTMSnapshots.count - 1 {
                            Rectangle()
                                .fill(AppTheme.dividerLine)
                                .frame(height: 1)
                                .padding(.leading, 44)
                        }
                    }
                }
                .background(AppTheme.subtleFill.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 10) {
                    Button("全选快照") {
                        viewModel.setAllTMSnapshotsSelection(true)
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Button("取消全选") {
                        viewModel.setAllTMSnapshotsSelection(false)
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Spacer()

                    Button("温和智能瘦身 20 GB（推荐）") {
                        viewModel.showAutoThinTMSnapshotsConfirm = true
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(viewModel.isRunningTMSnapshotCleanup)

                    Button {
                        viewModel.showDeleteTMSnapshotsConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            if viewModel.isRunningTMSnapshotCleanup {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text("释放选中快照 (\(selectedSnapshotCount))")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(selectedSnapshotCount == 0 || viewModel.isRunningTMSnapshotCleanup)
                }
                .padding(.top, 2)
            }
        }
        .elevatedCard(padding: 18, cornerRadius: 15)
    }

    // MARK: - 2. 六大高频零风险系统急救工具卡片网格

    private var maintenanceCardsGridSection: some View {
        let allActions = SystemMaintenanceActionKind.allCases
        let leftPair = [allActions[0], allActions[1]]
        let midPair = [allActions[2], allActions[3]]
        let bottomPair = [allActions[4], allActions[5]]

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.adjustable.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppTheme.brand)
                Text("高频系统小毛病一键无损急救（100% 零删文件）")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.textPrimary)
                StatusTagPill(text: "面向新手防呆设计", icon: "checkmark.shield.fill", tone: .emerald)
                Spacer()
            }
            .padding(.horizontal, 4)

            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(leftPair) { kind in
                        ToolboxActionCard(viewModel: viewModel, kind: kind)
                    }
                }
                HStack(alignment: .top, spacing: 14) {
                    ForEach(midPair) { kind in
                        ToolboxActionCard(viewModel: viewModel, kind: kind)
                    }
                }
                HStack(alignment: .top, spacing: 14) {
                    ForEach(bottomPair) { kind in
                        ToolboxActionCard(viewModel: viewModel, kind: kind)
                    }
                }
            }
        }
    }
}

private struct SnapshotMetricPillCard: View {
    let title: String
    let value: String
    let detail: String
    let icon: String
    let tone: SemanticTone

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tone.softBackground)
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tone.foreground)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textPrimary)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(AppTheme.subtleFill.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

private struct ToolboxActionCard: View {
    @ObservedObject var viewModel: AppViewModel
    let kind: SystemMaintenanceActionKind

    private var isRunningThis: Bool {
        viewModel.runningToolboxAction == kind
    }

    private var lastOutcome: SystemMaintenanceOutcome? {
        viewModel.toolboxLastOutcomes[kind]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(kind.tone.softBackground)
                        .frame(width: 38, height: 38)
                    Image(systemName: kind.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(kind.tone.foreground)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.rawValue)
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    StatusTagPill(text: "零文件删除 · 无损操作", tone: .emerald)
                }

                Spacer(minLength: 4)
            }

            Text(kind.symptomDescription)
                .font(.system(size: 11.5))
                .foregroundStyle(AppTheme.textPrimary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)

            Text(kind.noviceSafetyPromise)
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 2)

            if let outcome = lastOutcome {
                HStack(spacing: 6) {
                    Image(systemName: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(outcome.succeeded ? AppTheme.sage : AppTheme.ochre)
                    Text(outcome.summary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(outcome.succeeded ? AppTheme.sage : AppTheme.ochre)
                        .lineLimit(2)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((outcome.succeeded ? AppTheme.sage : AppTheme.ochre).opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack {
                Spacer()
                Button {
                    viewModel.triggerToolboxAction(kind)
                } label: {
                    HStack(spacing: 5) {
                        if isRunningThis {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .bold))
                        }
                        Text(isRunningThis ? "正在执行..." : kind.buttonTitle)
                    }
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(viewModel.runningToolboxAction != nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 206, alignment: .topLeading)
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.025), radius: 5, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
        }
    }
}
