import SwiftUI

struct CleanupHistoryView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    private var totalLifetimeFreed: Int64 {
        viewModel.historyRecords.reduce(0) { $0 + $1.totalFreedBytes }
    }

    private var totalTrashedItemsCount: Int {
        viewModel.historyRecords.reduce(0) { $0 + $1.entries.count }
    }

    private var totalRestoredItemsCount: Int {
        viewModel.historyRecords.reduce(0) { acc, rec in
            acc + rec.entries.filter { $0.restoredAt != nil }.count
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "clock.arrow.circlepath",
                iconTone: .accent,
                title: "清理审计日志与一键原位还原",
                subtitle: "完整记录废纸篓回收台账，支持一键原位还原"
            ) {
                HStack(spacing: 10) {
                    if !viewModel.historyRecords.isEmpty {
                        Button {
                            viewModel.showClearHistoryConfirm = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "eraser")
                                    .font(.system(size: 11.5, weight: .medium))
                                Text("清空台账记录")
                            }
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }

                    Button {
                        PermissionManager.openTrashInFinder()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("打开系统废纸篓")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                }
            }

            if viewModel.historyRecords.isEmpty {
                ContentUnavailableView(
                    "暂无清理记录",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("你通过本工具清理过的每一项文件都会在此留下完整路径台账，支持随时一键放回原处")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        HStack(spacing: 14) {
                            MetricSummaryCard(
                                title: "累计安全释放磁盘空间",
                                value: ByteFormatter.string(from: totalLifetimeFreed),
                                subtitle: "全部经由系统废纸篓安全回收",
                                icon: "sparkles",
                                tone: .emerald
                            )
                            MetricSummaryCard(
                                title: "历史执行清理批次",
                                value: "\(viewModel.historyRecords.count) 次",
                                subtitle: "共记录 \(totalTrashedItemsCount) 项（已原位还原 \(totalRestoredItemsCount) 项）",
                                icon: "arrow.uturn.backward.circle.fill",
                                tone: .ocean
                            )
                        }

                        ForEach(viewModel.historyRecords) { record in
                            let pendingEntries = record.entries.filter { $0.restoredAt == nil }

                            DisclosureGroup {
                                VStack(spacing: 0) {
                                    Rectangle()
                                        .fill(AppTheme.dividerLine)
                                        .frame(height: 1)
                                        .padding(.vertical, 8)

                                    ForEach(Array(record.entries.enumerated()), id: \.offset) { idx, entry in
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text("原路径：\(entry.originalPath)")
                                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Text("废纸篓位置：\(entry.trashedPath)  ·  [\(entry.category)]")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textTertiary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }

                                            Spacer(minLength: 8)

                                            Text(ByteFormatter.string(from: entry.sizeBytes))
                                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textSecondary)

                                            if entry.restoredAt != nil {
                                                StatusTagPill(
                                                    text: "已放回原处",
                                                    icon: "checkmark.circle.fill",
                                                    tone: .emerald
                                                )

                                                FinderRevealButton(
                                                    path: entry.originalPath,
                                                    tooltip: "在访达原位置查看已恢复的文件"
                                                )
                                            } else {
                                                Button {
                                                    Task {
                                                        await viewModel.restoreSingleHistoryEntry(
                                                            recordID: record.id,
                                                            trashedPath: entry.trashedPath
                                                        )
                                                    }
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: "arrow.uturn.backward")
                                                            .font(.system(size: 10.5, weight: .semibold))
                                                        Text("放回原处")
                                                            .font(.system(size: 11.5, weight: .medium))
                                                    }
                                                }
                                                .buttonStyle(SubtleSecondaryButtonStyle())
                                                .disabled(viewModel.isRestoringHistory)

                                                FinderRevealButton(
                                                    path: entry.trashedPath,
                                                    tooltip: "在废纸篓中定位该文件"
                                                )
                                            }
                                        }
                                        .padding(.vertical, 6)

                                        if idx < record.entries.count - 1 {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(AppTheme.brand.opacity(0.11))
                                            .frame(width: 36, height: 36)
                                        Image(systemName: "archivebox.fill")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(AppTheme.brand)
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 8) {
                                            Text(record.targetName)
                                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            StatusTagPill(text: record.operationType, tone: .accent)
                                        }
                                        Text("\(Self.dateFormatter.string(from: record.timestamp))  ·  共移入废纸篓 \(record.entries.count) 项")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }

                                    Spacer(minLength: 8)

                                    if pendingEntries.isEmpty {
                                        StatusTagPill(
                                            text: "整批已还原",
                                            icon: "checkmark.seal.fill",
                                            tone: .emerald
                                        )
                                    } else {
                                        Button {
                                            Task {
                                                await viewModel.restoreEntireHistoryBatch(recordID: record.id)
                                            }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "arrow.uturn.backward.circle")
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                Text("整批还原 (\(pendingEntries.count))")
                                                    .font(.system(size: 11.5, weight: .medium))
                                            }
                                        }
                                        .buttonStyle(SubtleSecondaryButtonStyle())
                                        .disabled(viewModel.isRestoringHistory)
                                    }

                                    Text(ByteFormatter.string(from: record.totalFreedBytes))
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.sage)
                                }
                                .padding(.vertical, 4)
                            }
                            .elevatedCard(padding: 14, cornerRadius: 12)
                        }
                    }
                    .padding(24)
                }
            }
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog(
            "确认清空历史审计台账记录？",
            isPresented: $viewModel.showClearHistoryConfirm,
            titleVisibility: .visible
        ) {
            Button("仅清空历史记录（不会删除或清倒废纸篓里的任何文件）", role: .destructive) {
                viewModel.clearAllCleanupHistory()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后将移除列表中的历史路径台账，但系统废纸篓内尚未清倒的文件仍会完好保留。")
        }
        .confirmationDialog(
            "确认还原至高危系统目录？",
            isPresented: Binding(
                get: { viewModel.pendingHighRiskRestore != nil },
                set: { if !$0 { viewModel.cancelPendingHighRiskRestore() } }
            ),
            titleVisibility: .visible
        ) {
            Button("确认还原并请求管理员授权", role: .destructive) {
                Task {
                    await viewModel.confirmPendingHighRiskRestore()
                }
            }
            Button("取消", role: .cancel) {
                viewModel.cancelPendingHighRiskRestore()
            }
        } message: {
            if let req = viewModel.pendingHighRiskRestore {
                let previewPaths = req.highRiskPaths.prefix(3).joined(separator: "\n")
                let moreSuffix = req.highRiskPaths.count > 3 ? "\n…等共 \(req.highRiskPaths.count) 处系统路径" : ""
                Text("本次还原包含系统级后台服务、特权助手或安装收据目录，将继续请求管理员密码并恢复 root:wheel 属主：\n\(previewPaths)\(moreSuffix)\n\n请确认这些文件来源可信后再继续。")
            }
        }
    }
}
