import SwiftUI
import AppKit

// MARK: - 子工作台 B：闲置项目构建产物扫描

struct StaleProjectArtifactsSubView: View {
    @ObservedObject var store: DevCleanerStore

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private var allItems: [ProjectArtifactItem] {
        store.projectArtifactGroups.flatMap(\.items)
    }

    private var selectedItems: [ProjectArtifactItem] {
        allItems.filter(\.isSelected)
    }

    private var selectedTotalBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var allDetectedBytes: Int64 {
        allItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var maxGroupBytes: Int64 {
        store.filteredProjectArtifactGroups.map(\.totalSizeBytes).max() ?? 1
    }

    var body: some View {
        VStack(spacing: 0) {
            // 工作区与阈值配置区
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label("监控工作区", systemImage: "folder.badge.gearshape")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(store.projectScanRoots, id: \.path) { rootURL in
                                HStack(spacing: 5) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(AppTheme.brand)
                                    Text(abbreviateHome(rootURL.path))
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Button {
                                        store.removeWorkspaceFolder(rootURL)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("移除该监控目录")
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(AppTheme.cardSurface)
                                .clipShape(Capsule())
                                .overlay {
                                    Capsule()
                                        .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
                                }
                            }
                        }
                    }

                    Button {
                        store.addWorkspaceFolderViaPanel()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppTheme.brand)
                            Text("添加目录...")
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Spacer()

                    Menu {
                        ForEach(StaleDaysThreshold.allCases) { opt in
                            Button {
                                store.staleDaysThreshold = opt
                                Task { await store.runProjectArtifactsScan() }
                            } label: {
                                if store.staleDaysThreshold == opt {
                                    Label(opt.label, systemImage: "checkmark")
                                } else {
                                    Text(opt.label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.brand)
                            Text(store.staleDaysThreshold.label)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Button {
                        Task { await store.runProjectArtifactsScan() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("扫描")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(store.isScanningProjectArtifacts || store.projectScanRoots.isEmpty)
                }

                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            FilterStatPill(
                                title: "全部产物",
                                icon: "folder.fill.badge.gearshape",
                                bytes: allDetectedBytes,
                                isActive: store.projectArtifactKindFilter == nil
                            ) {
                                store.projectArtifactKindFilter = nil
                            }

                            ForEach(ProjectArtifactKind.allCases) { kind in
                                let kindBytes = store.totalProjectArtifactBytes(for: kind)
                                if kindBytes > 0 || store.projectArtifactKindFilter == kind {
                                    FilterStatPill(
                                        title: kind.shortBadge,
                                        icon: kind.symbolName,
                                        bytes: kindBytes,
                                        isActive: store.projectArtifactKindFilter == kind
                                    ) {
                                        store.projectArtifactKindFilter = (store.projectArtifactKindFilter == kind) ? nil : kind
                                    }
                                }
                            }
                        }
                    }

                    Spacer()

                    ModernSearchField(
                        placeholder: "搜索项目名称...",
                        text: $store.projectSearchQuery,
                        width: 170
                    )

                    Button("仅选闲置项目") {
                        store.selectIdleProjectsOnly()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(store.projectArtifactGroups.isEmpty)

                    Button("取消全选") {
                        store.deselectAllProjectArtifacts()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(store.projectArtifactGroups.isEmpty)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if store.isScanningProjectArtifacts {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在极速分析项目源码最后活跃时间与构建产物目录...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.projectScanRoots.isEmpty {
                ContentUnavailableView {
                    Label("请先添加代码工作区目录", systemImage: "folder.badge.plus")
                } description: {
                    Text("点击上方「添加目录...」选择 ~/RiderProjects、~/Projects 等开发文件夹。")
                } actions: {
                    Button("选择代码工作区文件夹") {
                        store.addWorkspaceFolderViaPanel()
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                }
            } else if store.filteredProjectArtifactGroups.isEmpty {
                ContentUnavailableView {
                    Label(
                        store.hasScannedProjectArtifactsOnce
                            ? "未发现符合当前闲置天数的构建产物"
                            : "准备扫描闲置项目的构建与依赖产物",
                        systemImage: "shippingbox.and.arrow.backward"
                    )
                } description: {
                    Text(
                        store.hasScannedProjectArtifactsOnce
                            ? "可将右上角阈值切换为「显示全部项目（含近期活跃）」查看所有工程占用，或添加其他代码目录。"
                            : "严格校验同级是否存在 .csproj、package.json、Package.swift 或 Cargo.toml，绝不误伤手写 bin 脚本目录。"
                    )
                } actions: {
                    if !store.hasScannedProjectArtifactsOnce {
                        Button("立即开始扫描") {
                            Task { await store.runProjectArtifactsScan() }
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                    } else if store.staleDaysThreshold != .includeAll {
                        Button("切换为「显示全部项目（含近期活跃）」") {
                            store.staleDaysThreshold = .includeAll
                            Task { await store.runProjectArtifactsScan() }
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(store.filteredProjectArtifactGroups) { group in
                            DisclosureGroup {
                                VStack(spacing: 0) {
                                    Rectangle()
                                        .fill(AppTheme.dividerLine)
                                        .frame(height: 1)
                                        .padding(.vertical, 8)

                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                        HStack(spacing: 12) {
                                            CheckToggleBox(isChecked: item.isSelected) {
                                                store.toggleProjectArtifactItem(groupID: group.id, itemID: item.id)
                                            }

                                            Image(systemName: item.kind.symbolName)
                                                .font(.system(size: 13.5))
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .frame(width: 22)

                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(item.relativePath)
                                                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    StatusTagPill(text: item.kind.shortBadge, tone: .slate)
                                                }
                                                Text(item.markerProof)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(AppTheme.textSecondary)
                                            }

                                            Spacer()

                                            Text(ByteFormatter.string(from: item.sizeBytes))
                                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textPrimary)

                                            FinderRevealButton(path: item.path, tooltip: "在访达中查看该构建目录")
                                        }
                                        .padding(.vertical, 6)

                                        if idx < group.items.count - 1 {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                                .padding(.leading, 42)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    let allGroupSelected = group.items.allSatisfy(\.isSelected)
                                    CheckToggleBox(isChecked: allGroupSelected) {
                                        store.setProjectGroupSelection(groupID: group.id, selected: !allGroupSelected)
                                    }

                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 8) {
                                            Text(group.projectName)
                                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                                .foregroundStyle(AppTheme.textPrimary)

                                            StatusTagPill(
                                                text: group.idleDays == 0 ? "今日活跃" : (group.idleDays >= 30 ? "已闲置 \(group.idleDays) 天" : "\(group.idleDays) 天前活跃"),
                                                icon: group.idleDays >= 30 ? "clock.fill" : "bolt.fill",
                                                tone: group.idleDays >= 30 ? .emerald : .ocean
                                            )

                                            if group.isSelfCleanerRepo {
                                                StatusTagPill(text: "本工具源码工程", tone: .accent)
                                            }

                                            StatusTagPill(text: group.uniqueKindsSummary, tone: .slate)
                                        }

                                        ProportionalVolumeBar(
                                            value: group.totalSizeBytes,
                                            maxTotal: maxGroupBytes,
                                            tint: group.idleDays >= 30 ? AppTheme.sage : AppTheme.brand
                                        )
                                        .frame(maxWidth: 320)

                                        Text("\(abbreviateHome(group.projectRootURL.path))  ·  最近源码变更 \(Self.shortDateFormatter.string(from: group.lastSourceModifiedDate))  ·  含 \(group.items.count) 个产物目录")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(AppTheme.textTertiary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }

                                    Spacer()

                                    Text(ByteFormatter.string(from: group.totalSizeBytes))
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textPrimary)

                                    FinderRevealButton(path: group.projectRootURL.path, tooltip: "在访达打开项目根目录")
                                }
                                .padding(.vertical, 4)
                            }
                            .elevatedCard(padding: 14, cornerRadius: 12)
                        }
                    }
                    .padding(24)
                }
            }

            StickyActionFooter(
                safetyHint: "零源码损耗：仅移走编译输出与依赖缓存，项目源码、.git 仓库及配置文件 100% 完好",
                selectedCount: selectedItems.count,
                selectedBytes: selectedTotalBytes,
                buttonTitle: store.isExecutingCleanup ? "正在移入废纸篓..." : "清理已选项目构建产物",
                isProcessing: store.isExecutingCleanup
            ) {
                store.showProjectArtifactsConfirm = true
            }
        }
        .task {
            if !store.hasScannedProjectArtifactsOnce {
                await store.runProjectArtifactsScan()
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedItems.count) 个项目构建产物目录移入废纸篓？",
            isPresented: $store.showProjectArtifactsConfirm,
            titleVisibility: .visible
        ) {
            Button("移入废纸篓（预计释放 \(ByteFormatter.string(from: selectedTotalBytes))）", role: .destructive) {
                Task { await store.executeSelectedProjectArtifactsCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("日后重新开发该项目时执行 npm install / dotnet build / swift build 即可自动重建。")
        }
    }

    private func abbreviateHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}
