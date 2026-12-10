import SwiftUI
import AppKit

/// 第 4 步核心视图：通用二进制架构无损瘦身（剥离非本机芯片冗余指令集 · 强制开启 APFS 零拷贝废纸篓备份与原厂签名保护）
struct UniversalThinningView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var store: UniversalThinningStore

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.store = viewModel.universalThinningStore
    }

    var body: some View {
        let hostArch = HostCPUArchitecture.current
        let eligibleApps = store.universalCandidates.filter { !$0.isLocked }
        let totalEligibleBytes = eligibleApps.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let selectedApps = eligibleApps.filter(\.isSelected)
        let selectedBytes = selectedApps.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        let shieldedMASCount = store.universalCandidates.filter(\.isLocked).count

        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "cpu.fill",
                iconTone: .accent,
                title: "应用架构无损瘦身",
                subtitle: "本机 \(hostArch.chipDisplayName) · 剥离冗余 \(hostArch.redundantArchDisplayName) 切片（自动备份可还原）"
            ) {
                HStack(spacing: 10) {
                    ModernSearchField(
                        placeholder: "搜索应用名称或 Bundle ID...",
                        text: $store.universalSearchQuery,
                        width: 210
                    )

                    Button {
                        Task {
                            await store.runUniversalBinaryScan()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(store.isScanningUniversalApps ? "巡检中..." : "重新扫描")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(store.isScanningUniversalApps)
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
                    subtitle: selectedApps.isEmpty ? "默认全不选 · 请按需勾选" : "已选 \(selectedApps.count) 款第三方应用",
                    icon: "scalemass.fill",
                    tone: selectedApps.isEmpty ? .slate : .ocean
                )

                MetricSummaryCard(
                    title: "自动免疫与纯原生应用",
                    value: "\(shieldedMASCount + store.universalSingleArchCount) 款",
                    subtitle: "\(shieldedMASCount) 款商店签名保护 · \(store.universalSingleArchCount) 款已是纯单架构",
                    icon: "checkmark.shield.fill",
                    tone: .emerald
                )
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 12)

            // 筛选栏与强制备份安全兜底说明
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        SegmentedTabStrip(
                            items: UniversalThinFilterMode.allCases,
                            selection: $store.universalFilterMode,
                            titleProvider: { $0.rawValue }
                        )

                        StatusTagPill(
                            text: "APFS 原版备份已开启",
                            icon: "checkmark.shield.fill",
                            tone: .emerald
                        )
                        .help("瘦身前强制通过 APFS 零拷贝备份原版 .app 至废纸篓，随时可一键还原")
                    }
                }

                Spacer(minLength: 6)

                let recommendedIDs = Set(
                    store.universalCandidates
                        .filter { !$0.isLocked && !$0.isRunning && !$0.hasSelfCheckRuntimeHint && $0.reclaimableBytes >= 5_000_000 }
                        .map(\.id)
                )
                let currentSelectedIDs = Set(selectedApps.map(\.id))

                SelectionPresetChip(
                    title: "推荐勾选",
                    activeTitle: "已按推荐勾选",
                    count: recommendedIDs.count,
                    isActive: !recommendedIDs.isEmpty && currentSelectedIDs == recommendedIDs,
                    isDisabled: recommendedIDs.isEmpty
                ) {
                    store.selectRecommendedUniversalApps()
                }
                .help("推荐勾选纯原生可安全瘦身应用（自动避开运行中与自校验框架应用）")

                Button("全不选") {
                    store.deselectAllUniversalApps()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(selectedApps.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            // 主列表内容区
            if store.isScanningUniversalApps {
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
            } else if store.filteredUniversalCandidates.isEmpty {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(AppTheme.sage.opacity(0.12))
                            .frame(width: 58, height: 58)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(AppTheme.sage)
                    }
                    Text(store.hasScannedUniversalAppsOnce ? "当前筛选条件下没有待瘦身的双架构应用" : "准备巡检应用双架构冗余体积")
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
                        ForEach(store.filteredUniversalCandidates) { cand in
                            UniversalCandidateCardRow(
                                candidate: cand,
                                hostArch: hostArch,
                                onToggle: {
                                    store.toggleUniversalAppSelection(id: cand.id)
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
                safetyHint: "零损坏兜底：瘦身前强制将原版 .app 通过 APFS 零拷贝备份至废纸篓，确认启动正常后再清空废纸篓，异常可一键还原",
                selectedCount: selectedApps.count,
                selectedBytes: selectedBytes,
                buttonTitle: "一键无损架构瘦身",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                store.showUniversalThinConfirm = true
            }
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog(
            "确认对已选的 \(selectedApps.count) 款应用执行无损架构瘦身？",
            isPresented: $store.showUniversalThinConfirm,
            titleVisibility: .visible
        ) {
            Button("备份原版并剥离 \(hostArch.redundantArchDisplayName) 切片（省 \(ByteFormatter.string(from: selectedBytes))）", role: .destructive) {
                Task {
                    await store.executeSelectedUniversalThinning()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机为 \(hostArch.chipDisplayName)。瘦身前会自动将原版应用通过 APFS 零拷贝备份至系统废纸篓：\n1. 请先启动瘦身后的软件确认正常，再清空废纸篓释放空间；\n2. 万一个别软件内置自校验报错，直接在「清理审计日志」点击「放回原处」即可秒级还原原版！")
        }
        .task {
            if !store.hasScannedUniversalAppsOnce && !store.isScanningUniversalApps {
                await store.runUniversalBinaryScan()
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
                        .layoutPriority(1)

                    Text("v\(candidate.app.version)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                        .fixedSize()

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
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
                                if candidate.hasSelfCheckRuntimeHint {
                                    StatusTagPill(
                                        text: "Electron/CEF · 建议单独测试",
                                        icon: "exclamationmark.circle.fill",
                                        tone: .amber
                                    )
                                }
                                if candidate.isRunning {
                                    StatusTagPill(
                                        text: "运行中 · 将自动优雅退出",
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
                        }
                    }
                }

                Text(candidate.immunity == .appStoreProtected
                     ? "来自 Mac App Store 的应用受商店收据与增量更新校验约束，已自动锁定免瘦身以确保后续商店更新顺畅。"
                     : "瘦身变化：\(ByteFormatter.string(from: candidate.totalAppBytes)) → \(ByteFormatter.string(from: candidate.estimatedAfterBytes))（自动在废纸篓备份原版 .app）")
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
