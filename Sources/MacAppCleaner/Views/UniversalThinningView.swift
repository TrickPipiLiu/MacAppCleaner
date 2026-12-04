import SwiftUI
import AppKit

/// 第 4 步核心视图：通用二进制架构无损瘦身（剥离非本机芯片冗余指令集 · 自动豁免 App Store 与 CodeResources 封签资源）
struct UniversalThinningView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        let hostArch = HostCPUArchitecture.current
        let eligibleApps = viewModel.universalCandidates.filter { !$0.isLocked }
        let totalEligibleBytes = eligibleApps.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let selectedApps = eligibleApps.filter(\.isSelected)
        let selectedBytes = selectedApps.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let shieldedMASCount = viewModel.universalCandidates.filter(\.isLocked).count

        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "cpu.fill",
                iconTone: .accent,
                title: "应用架构无损瘦身",
                subtitle: "本机芯片 \(hostArch.chipDisplayName) · 剥离第三方应用内无用的 \(hostArch.redundantArchDisplayName) 指令集切片（自动保护原厂签名与 App Store 应用）"
            ) {
                HStack(spacing: 10) {
                    ModernSearchField(
                        placeholder: "搜索应用名称或 Bundle ID...",
                        text: $viewModel.universalSearchQuery,
                        width: 210
                    )

                    Button {
                        Task {
                            await viewModel.runUniversalBinaryScan()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(viewModel.isScanningUniversalApps ? "巡检中..." : "重新扫描")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(viewModel.isScanningUniversalApps)
                }
            }

            // 顶部三联核心指标卡
            HStack(spacing: 14) {
                MetricSummaryCard(
                    title: "可安全剥离冗余体积",
                    value: ByteFormatter.string(from: totalEligibleBytes),
                    subtitle: "共 \(eligibleApps.count) 款独立分发双架构应用可减重",
                    icon: "cpu.fill",
                    tone: .accent
                )

                MetricSummaryCard(
                    title: "当前已勾选瘦身",
                    value: ByteFormatter.string(from: selectedBytes),
                    subtitle: selectedApps.isEmpty ? "未勾选任何应用" : "已选 \(selectedApps.count) 款第三方应用",
                    icon: "scalemass.fill",
                    tone: selectedApps.isEmpty ? .slate : .ocean
                )

                MetricSummaryCard(
                    title: "自动免疫与纯原生应用",
                    value: "\(shieldedMASCount + viewModel.universalSingleArchCount) 款",
                    subtitle: "\(shieldedMASCount) 款商店签名保护 · \(viewModel.universalSingleArchCount) 款已是纯单架构",
                    icon: "checkmark.shield.fill",
                    tone: .emerald
                )
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 12)

            // 筛选栏与 APFS 原版备份开关
            HStack(spacing: 12) {
                SegmentedTabStrip(
                    items: UniversalThinFilterMode.allCases,
                    selection: $viewModel.universalFilterMode,
                    titleProvider: { $0.rawValue }
                )

                Spacer()

                Toggle("瘦身前在废纸篓备份原版（支持一键还原）", isOn: $viewModel.backupBeforeUniversalThin)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(AppTheme.brand)

                Button("智能推荐勾选") {
                    viewModel.selectRecommendedUniversalApps()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())

                Button("全不选") {
                    viewModel.deselectAllUniversalApps()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            // 主列表内容区
            if viewModel.isScanningUniversalApps {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在并行解析 /Applications 内所有 Mach-O 架构头与 CodeResources 封条...")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("全程纯原生读取前 400 字节文件头，无需调用命令行开发者工具")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredUniversalCandidates.isEmpty {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(AppTheme.sage.opacity(0.12))
                            .frame(width: 58, height: 58)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(AppTheme.sage)
                    }
                    Text(viewModel.hasScannedUniversalAppsOnce ? "当前筛选条件下没有待瘦身的双架构应用" : "准备巡检应用双架构冗余体积")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("所有已安装的第三方应用若仅含 \(hostArch.chipDisplayName) 原生切片，说明已处于最优精简状态。")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.filteredUniversalCandidates) { cand in
                            UniversalCandidateCardRow(
                                candidate: cand,
                                hostArch: hostArch,
                                onToggle: {
                                    viewModel.toggleUniversalAppSelection(id: cand.id)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 6)
                }
            }

            // 底部统一操作栏
            StickyActionFooter(
                safetyHint: viewModel.backupBeforeUniversalThin
                    ? "已开启 APFS 零拷贝废纸篓原版备份：确认瘦身后运行正常再清空废纸篓即可释放空间，随时可一键放回原处"
                    : "当前为直接原地瘦身模式：剥离后立即释放硬盘空间（不向废纸篓写入原版备份）",
                selectedCount: selectedApps.count,
                selectedBytes: selectedBytes,
                buttonTitle: "一键无损架构瘦身",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                viewModel.showUniversalThinConfirm = true
            }
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog(
            "确认对已选的 \(selectedApps.count) 款应用执行无损架构瘦身？",
            isPresented: $viewModel.showUniversalThinConfirm,
            titleVisibility: .visible
        ) {
            Button("确认剥离 \(hostArch.redundantArchDisplayName) 冗余指令（省 \(ByteFormatter.string(from: selectedBytes))）", role: .destructive) {
                Task {
                    await viewModel.executeSelectedUniversalThinning()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(viewModel.backupBeforeUniversalThin
                 ? "本机为 \(hostArch.chipDisplayName)，剥离无用的 \(hostArch.redundantArchDisplayName) 代码切片不会影响运行性能与任何用户数据。\n\n原版应用将先通过 APFS 零拷贝备份至系统废纸篓，万一个别软件内置自校验报错，可在「清理审计日志」一键放回原版。"
                 : "本机为 \(hostArch.chipDisplayName)，将直接原地剥离无用的 \(hostArch.redundantArchDisplayName) 代码切片并立即释放 \(ByteFormatter.string(from: selectedBytes)) 空间。")
        }
        .task {
            if !viewModel.hasScannedUniversalAppsOnce && !viewModel.isScanningUniversalApps {
                await viewModel.runUniversalBinaryScan()
            }
        }
    }
}

private struct UniversalCandidateCardRow: View {
    let candidate: UniversalThinCandidateApp
    let hostArch: HostCPUArchitecture
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            CheckToggleBox(
                isChecked: candidate.isSelected,
                isLocked: candidate.isLocked,
                action: onToggle
            )

            Image(nsImage: candidate.app.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(candidate.app.displayName)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    Text("v\(candidate.app.version)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)

                    if candidate.immunity == .appStoreProtected {
                        StatusTagPill(
                            text: "App Store 签名保护 · 自动豁免",
                            icon: "lock.shield.fill",
                            tone: .emerald
                        )
                    } else {
                        StatusTagPill(
                            text: "\(candidate.binaryEntries.count) 个双架构组件",
                            tone: .accent
                        )
                        if candidate.skippedRawSealedCount > 0 {
                            StatusTagPill(
                                text: "已避让 \(candidate.skippedRawSealedCount) 个封签文件",
                                tone: .slate
                            )
                        }
                        if candidate.isRunning {
                            StatusTagPill(
                                text: "运行中（执行时将自动优雅退出）",
                                icon: "bolt.fill",
                                tone: .amber
                            )
                        }
                        if candidate.requiresAdmin {
                            StatusTagPill(
                                text: "需管理员密码",
                                icon: "key.fill",
                                tone: .slate
                            )
                        }
                    }

                    Spacer(minLength: 8)
                }

                Text(candidate.immunity == .appStoreProtected
                     ? "来自 Mac App Store 的应用受商店收据与增量更新校验约束，已自动锁定免瘦身以确保后续商店更新顺畅。"
                     : "瘦身变化：\(ByteFormatter.string(from: candidate.totalAppBytes)) → \(ByteFormatter.string(from: candidate.estimatedAfterBytes))（保留完整 \(hostArch.chipDisplayName) 原生性能）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            VStack(alignment: .trailing, spacing: 3) {
                Text(candidate.isLocked
                     ? ByteFormatter.string(from: candidate.reclaimableBytes)
                     : "-\(ByteFormatter.string(from: candidate.reclaimableBytes))")
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(candidate.isLocked ? AppTheme.textTertiary : AppTheme.brand)

                Text(candidate.isLocked ? "受保护未勾选" : "可减重 \(candidate.savingsPercentage)%")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(candidate.isLocked ? AppTheme.textTertiary : AppTheme.sage)
            }
            .frame(minWidth: 92, alignment: .trailing)

            FinderRevealButton(path: candidate.app.bundleURL.path, tooltip: "在访达中查看该应用")
        }
        .elevatedCard(padding: 13, cornerRadius: 12)
        .opacity(candidate.isLocked ? 0.78 : 1.0)
    }
}
