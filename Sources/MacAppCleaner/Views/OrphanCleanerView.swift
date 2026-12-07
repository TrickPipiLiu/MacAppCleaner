import SwiftUI

struct OrphanCleanerView: View {
    @ObservedObject var viewModel: AppViewModel

    private var selectedItemsCount: Int {
        viewModel.orphanGroups.flatMap(\.items).filter(\.isSelected).count
    }

    private var selectedTotalBytes: Int64 {
        viewModel.orphanGroups.flatMap(\.items).filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    private var allOrphanBytes: Int64 {
        viewModel.orphanGroups.reduce(0) { $0 + $1.totalSizeBytes }
    }

    private var brokenLaunchGroupsCount: Int {
        viewModel.orphanGroups.filter(\.hasBrokenLaunchItem).count
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "sparkles.rectangle.stack.fill",
                iconTone: .amber,
                title: "孤儿残留深度扫描",
                subtitle: "比对现存应用，揪出已删软件的无主残留"
            ) {
                HStack(spacing: 10) {
                    ModernSearchField(
                        placeholder: "过滤标识符或路径...",
                        text: $viewModel.orphanSearchQuery,
                        width: 210
                    )

                    Button {
                        Task { await viewModel.runOrphanScan() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "radar")
                                .font(.system(size: 12, weight: .semibold))
                            Text(viewModel.hasScannedOrphansOnce ? "重新扫描" : "开始深度扫描")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(viewModel.isScanningOrphans)
                }
            }

            if viewModel.isScanningOrphans {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在交叉比对全盘已安装应用与 ~/Library、/Library 遗留数据...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                    Button("停止扫描") {
                        viewModel.cancelOrphanScan()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !viewModel.hasScannedOrphansOnce {
                ContentUnavailableView {
                    Label("准备扫描历史孤儿残留", systemImage: "sparkles.rectangle.stack")
                } description: {
                    Text("自动豁免 com.apple.* 原生组件、常见命令行开发配置以及本机仍在使用的应用数据")
                } actions: {
                    Button("立即开始深度扫描") {
                        Task { await viewModel.runOrphanScan() }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                }
            } else if viewModel.filteredOrphanGroups.isEmpty {
                ContentUnavailableView(
                    "非常干净！未发现孤儿残留",
                    systemImage: "checkmark.circle.fill",
                    description: Text("当前未检测到脱离宿主应用的遗留数据或失效启动项")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        HStack(spacing: 14) {
                            MetricSummaryCard(
                                title: "检出孤儿应用分组",
                                value: "\(viewModel.orphanGroups.count) 组",
                                subtitle: "已排除全盘现存软件",
                                icon: "square.stack.3d.up.fill",
                                tone: .ocean
                            )
                            MetricSummaryCard(
                                title: "失效后台自启残留",
                                value: "\(brokenLaunchGroupsCount) 组",
                                subtitle: "指向的可执行文件已丢失",
                                icon: "bolt.trianglebadge.exclamationmark.fill",
                                tone: brokenLaunchGroupsCount > 0 ? .crimson : .emerald
                            )
                            MetricSummaryCard(
                                title: "孤儿残留累计占用",
                                value: ByteFormatter.string(from: allOrphanBytes),
                                subtitle: "当前已勾选 \(ByteFormatter.string(from: selectedTotalBytes))",
                                icon: "internaldrive.fill",
                                tone: .amber
                            )
                        }

                        ForEach(viewModel.filteredOrphanGroups) { group in
                            DisclosureGroup {
                                VStack(spacing: 0) {
                                    Rectangle()
                                        .fill(AppTheme.dividerLine)
                                        .frame(height: 1)
                                        .padding(.vertical, 8)

                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                        LeftoverRowView(item: item) {
                                            viewModel.toggleOrphanItem(groupID: group.id, itemID: item.id)
                                        }
                                        .padding(.vertical, 8)

                                        if idx < group.items.count - 1 {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                                .padding(.leading, 48)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    let allSelected = group.items.allSatisfy(\.isSelected)
                                    CheckToggleBox(isChecked: allSelected) {
                                        viewModel.setOrphanGroupSelection(groupID: group.id, selected: !allSelected)
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 8) {
                                            Text(group.displayTitle)
                                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                                .foregroundStyle(AppTheme.textPrimary)

                                            if group.hasBrokenLaunchItem {
                                                StatusTagPill(text: "含失效后台自启项", icon: "exclamationmark.triangle.fill", tone: .crimson)
                                            }

                                            StatusTagPill(
                                                text: group.highestConfidence.rawValue,
                                                tone: group.highestConfidence == .heuristic ? .amber : .emerald
                                            )
                                        }

                                        Text("\(group.identifierHint)  ·  共 \(group.items.count) 处遗留路径")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }

                                    Spacer()

                                    Button {
                                        viewModel.ignoreOrphanGroup(group)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "eye.slash")
                                                .font(.system(size: 11, weight: .medium))
                                            Text("忽略此组")
                                                .font(.system(size: 11, weight: .medium))
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .background(AppTheme.subtleFill)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .help("将该分组永久加入保护白名单（保留存档/词库不再提示）")

                                    Text(ByteFormatter.string(from: group.totalSizeBytes))
                                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textPrimary)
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
                safetyHint: "孤儿残留移入废纸篓后完整记录原路径，万一需要恢复旧软件存档可一键放回",
                selectedCount: selectedItemsCount,
                selectedBytes: selectedTotalBytes,
                buttonTitle: viewModel.isExecutingCleanup ? "正在安全移入废纸篓..." : "清理已选孤儿残留",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                viewModel.showOrphansConfirm = true
            }
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog(
            "确认将选中的 \(selectedItemsCount) 项孤儿残留移入废纸篓？",
            isPresented: $viewModel.showOrphansConfirm,
            titleVisibility: .visible
        ) {
            Button("移入废纸篓 (\(ByteFormatter.string(from: selectedTotalBytes)))", role: .destructive) {
                Task { await viewModel.executeSelectedOrphansCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有文件将安全移入废纸篓并记录审计日志，不破坏任何系统文件。")
        }
    }
}
