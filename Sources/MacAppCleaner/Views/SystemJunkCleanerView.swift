import SwiftUI
import AppKit

struct SystemJunkCleanerView: View {
    @ObservedObject var viewModel: AppViewModel

    private var selectedItems: [SystemJunkItem] {
        viewModel.systemJunkItems.filter(\.isSelected)
    }

    private var selectedTotalBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var allDetectedBytes: Int64 {
        viewModel.systemJunkItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var safeTierBytes: Int64 {
        viewModel.systemJunkItems
            .filter { $0.safetyTier == .safeAutoReclaim }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    private var installerBytes: Int64 {
        viewModel.systemJunkItems
            .filter { $0.kind == .downloadedInstallers }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "wand.and.stars",
                iconTone: .emerald,
                title: "日常系统与应用垃圾清理",
                subtitle: "清理应用运行缓存、崩溃日志与残留安装包"
            ) {
                HStack(spacing: 10) {
                    ModernSearchField(
                        placeholder: "搜索应用、日志或安装包...",
                        text: $viewModel.systemJunkSearchQuery,
                        width: 205
                    )

                    Button {
                        Task { await viewModel.runSystemJunkScan() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(viewModel.hasScannedSystemJunkOnce ? "重新扫描" : "开始扫描")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(viewModel.isScanningSystemJunk)
                }
            }

            // 二级分类胶囊筛选栏 + 快捷勾选策略
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        JunkKindFilterPill(
                            title: "全部类别",
                            icon: "square.stack.3d.up.fill",
                            bytes: allDetectedBytes,
                            isActive: viewModel.systemJunkKindFilter == nil
                        ) {
                            viewModel.systemJunkKindFilter = nil
                        }

                        ForEach(SystemJunkKind.allCases) { kind in
                            JunkKindFilterPill(
                                title: kind.shortTitle,
                                icon: kind.icon,
                                bytes: viewModel.totalSystemJunkBytes(for: kind),
                                isActive: viewModel.systemJunkKindFilter == kind
                            ) {
                                viewModel.systemJunkKindFilter = (viewModel.systemJunkKindFilter == kind) ? nil : kind
                            }
                        }
                    }
                }

                Spacer(minLength: 8)

                let recommendedIDs = Set(
                    viewModel.systemJunkItems
                        .filter { $0.safetyTier == .safeAutoReclaim && !$0.requiresAdmin }
                        .map(\.id)
                )
                let currentSelectedIDs = Set(selectedItems.map(\.id))
                let isRecommendedActive = !recommendedIDs.isEmpty && currentSelectedIDs == recommendedIDs

                SelectionPresetChip(
                    title: "推荐勾选",
                    activeTitle: "已按推荐勾选",
                    count: recommendedIDs.count,
                    isActive: isRecommendedActive,
                    isDisabled: recommendedIDs.isEmpty
                ) {
                    if viewModel.systemJunkKindFilter == .downloadedInstallers {
                        viewModel.systemJunkKindFilter = nil
                    }
                    viewModel.selectRecommendedSystemJunkOnly()
                }
                .help("勾选所有无损纯缓存与崩溃日志（不含安装包与需管理员项）")

                Button("取消全选") {
                    viewModel.deselectAllSystemJunk()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(selectedItems.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if viewModel.isScanningSystemJunk {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在扫描日常系统与应用垃圾...")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                    HStack(spacing: 7) {
                        StatusTagPill(text: "运行缓存", icon: "bolt.fill", tone: .accent)
                        StatusTagPill(text: "沙盒纯缓存", icon: "shippingbox.fill", tone: .emerald)
                        StatusTagPill(text: "崩溃日志", icon: "doc.text.fill", tone: .ocean)
                        StatusTagPill(text: "残留安装包", icon: "opticaldiscdrive.fill", tone: .amber)
                    }
                    Text("100% 隔离保护账号密码、浏览器书签与聊天记录")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredSystemJunkItems.isEmpty {
                ContentUnavailableView {
                    Label(
                        viewModel.hasScannedSystemJunkOnce ? "非常干净，当前筛选下无垃圾堆积" : "准备扫描日常系统与应用垃圾",
                        systemImage: "wand.and.stars"
                    )
                } description: {
                    Text("严守安全边界：仅清理 Caches / Logs / 窗口快照与残留 .dmg/.pkg，100% 隔离保护登录态、浏览器书签与聊天记录。")
                } actions: {
                    if !viewModel.hasScannedSystemJunkOnce {
                        Button("立即开始垃圾扫描") {
                            Task { await viewModel.runSystemJunkScan() }
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                    } else if viewModel.systemJunkKindFilter != nil || !viewModel.systemJunkSearchQuery.isEmpty {
                        Button("重置筛选条件") {
                            viewModel.systemJunkKindFilter = nil
                            viewModel.systemJunkSearchQuery = ""
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        // 顶部三列核心空间指标汇总卡
                        HStack(spacing: 14) {
                            MetricSummaryCard(
                                title: "可无损直清缓存与日志",
                                value: ByteFormatter.string(from: safeTierBytes),
                                subtitle: "不退登录 · 不碰聊天记录",
                                icon: "sparkles",
                                tone: .emerald
                            )
                            MetricSummaryCard(
                                title: "下载目录残留安装镜像",
                                value: ByteFormatter.string(from: installerBytes),
                                subtitle: "仅识别 .dmg / .pkg（默认不勾选）",
                                icon: "opticaldiscdrive.fill",
                                tone: installerBytes > 0 ? .amber : .slate
                            )
                            MetricSummaryCard(
                                title: "当前已勾选释放合计",
                                value: ByteFormatter.string(from: selectedTotalBytes),
                                subtitle: "共勾选 \(selectedItems.count) 项 · 全部进入废纸篓",
                                icon: "trash.circle.fill",
                                tone: .accent
                            )
                        }

                        ForEach(SystemJunkKind.allCases) { kind in
                            let groupItems = viewModel.filteredSystemJunkItems.filter { $0.kind == kind }
                            if !groupItems.isEmpty {
                                let kindBytes = groupItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Image(systemName: kind.icon)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(AppTheme.brand)
                                        Text(kind.rawValue)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        StatusTagPill(text: "\(groupItems.count) 项 · \(ByteFormatter.string(from: kindBytes))", tone: .accent)

                                        if kind == .downloadedInstallers {
                                            Text("默认不自动勾选，确认对应软件已装好后再勾选回收")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(AppTheme.ochre)
                                        }

                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)

                                    VStack(spacing: 0) {
                                        ForEach(Array(groupItems.enumerated()), id: \.element.id) { idx, item in
                                            SystemJunkRowView(
                                                item: item,
                                                onToggle: {
                                                    viewModel.toggleSystemJunkSelection(id: item.id)
                                                },
                                                onIgnore: {
                                                    viewModel.ignoreSystemJunkItem(item)
                                                }
                                            )
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 11)

                                            if idx < groupItems.count - 1 {
                                                Rectangle()
                                                    .fill(AppTheme.dividerLine)
                                                    .frame(height: 1)
                                                    .padding(.leading, 50)
                                            }
                                        }
                                    }
                                    .elevatedCard(padding: 0, cornerRadius: 12)
                                }
                            }
                        }
                    }
                    .padding(24)
                }
            }

            let hasInstallerSelected = selectedItems.contains { $0.kind == .downloadedInstallers }
            StickyActionFooter(
                safetyHint: "仅移入废纸篓 · 不碰登录态与聊天记录",
                selectedCount: selectedItems.count,
                selectedBytes: selectedTotalBytes,
                buttonTitle: viewModel.isExecutingCleanup ? "正在安全移入废纸篓..." : "移入废纸篓释放空间",
                isProcessing: viewModel.isExecutingCleanup,
                isDestructive: hasInstallerSelected,
                buttonIcon: hasInstallerSelected ? "trash.fill" : "sparkles"
            ) {
                viewModel.showSystemJunkConfirm = true
            }
        }
        .background(AppTheme.canvasBackground)
        .task {
            if !viewModel.hasScannedSystemJunkOnce {
                await viewModel.runSystemJunkScan()
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedItems.count) 项日常缓存与垃圾移入废纸篓？",
            isPresented: $viewModel.showSystemJunkConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（预计释放 \(ByteFormatter.string(from: selectedTotalBytes))）", role: .destructive) {
                Task { await viewModel.executeSelectedSystemJunkCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有文件均移入系统废纸篓并记录原始路径，不会删除任何账号密码、浏览器书签或聊天记录。")
        }
    }
}

private struct JunkKindFilterPill: View {
    let title: String
    let icon: String
    let bytes: Int64
    let isActive: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(ByteFormatter.string(from: bytes))
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(isActive ? Color.white.opacity(0.22) : AppTheme.subtleFill)
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(isActive ? AppTheme.brand : AppTheme.cardSurface)
            .foregroundStyle(isActive ? Color.white : AppTheme.textPrimary)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isActive ? Color.clear : AppTheme.borderSubtle, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct SystemJunkRowView: View {
    let item: SystemJunkItem
    let onToggle: () -> Void
    let onIgnore: () -> Void

    private var tierTone: SemanticTone {
        switch item.safetyTier {
        case .safeAutoReclaim: return .emerald
        case .activeAppDefer: return .ocean
        case .manualConfirmInstaller: return .amber
        }
    }

    private var shortTierBadge: String {
        switch item.safetyTier {
        case .safeAutoReclaim: return "安全纯缓存/日志"
        case .activeAppDefer: return "宿主运行中 · 建议退出再清"
        case .manualConfirmInstaller: return "安装镜像 · 按需勾选"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            CheckToggleBox(isChecked: item.isSelected, action: onToggle)

            Button(action: onToggle) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppTheme.subtleFill)
                            .frame(width: 32, height: 32)
                        Image(systemName: item.kind.icon)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 8) {
                            Text(item.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)

                            StatusTagPill(text: shortTierBadge, tone: tierTone)

                            if item.requiresAdmin {
                                StatusTagPill(text: "系统级", icon: "lock.fill", tone: .amber)
                            }
                        }

                        Text(item.path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(item.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(item.safetyTier == .manualConfirmInstaller ? AppTheme.ochre : AppTheme.textSecondary)
                    }

                    Spacer(minLength: 12)

                    Text(ByteFormatter.string(from: item.sizeBytes))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onIgnore) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textTertiary)
                    .frame(width: 28, height: 28)
                    .background(AppTheme.subtleFill)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("加入永久忽略白名单（以后不再扫描提示此项）")

            FinderRevealButton(path: item.path, tooltip: "在访达中定位核实该文件")
        }
        .interactiveHover(
            cornerRadius: 8,
            hoverFill: AppTheme.subtleFill.opacity(0.45),
            hoverBorder: .clear
        )
        .contextMenu {
            Button {
                PermissionManager.revealInFinder(path: item.path)
            } label: {
                Label("在访达中查看", systemImage: "folder")
            }
            Button {
                onIgnore()
            } label: {
                Label("加入忽略白名单（以后不再提示）", systemImage: "eye.slash")
            }
        }
    }
}
