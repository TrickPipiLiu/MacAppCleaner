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

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "clock.arrow.circlepath",
                iconTone: .accent,
                title: "清理审计日志与恢复引导",
                subtitle: "完整记录每一次移入废纸篓的原路径与目标路径；在清空系统废纸篓前，所有文件均可随时定位找回"
            ) {
                Button {
                    PermissionManager.revealInFinder(path: "\(NSHomeDirectory())/.Trash")
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("打开系统废纸篓")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
            }

            if viewModel.historyRecords.isEmpty {
                ContentUnavailableView(
                    "暂无清理记录",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("你通过本工具清理过的每一项文件都会在此留下完整路径台账，支持随时在废纸篓找回")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        HStack(spacing: 14) {
                            MetricSummaryCard(
                                title: "累计安全释放磁盘空间",
                                value: ByteFormatter.string(from: totalLifetimeFreed),
                                subtitle: "全部经由废纸篓安全回收",
                                icon: "sparkles",
                                tone: .emerald
                            )
                            MetricSummaryCard(
                                title: "历史执行清理批次",
                                value: "\(viewModel.historyRecords.count) 次",
                                subtitle: "共移入废纸篓 \(totalTrashedItemsCount) 个项目",
                                icon: "list.bullet.clipboard.fill",
                                tone: .ocean
                            )
                        }

                        ForEach(viewModel.historyRecords) { record in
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

                                            Spacer()

                                            Text(ByteFormatter.string(from: entry.sizeBytes))
                                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textSecondary)

                                            FinderRevealButton(path: entry.trashedPath, tooltip: "在废纸篓中定位该文件以便放回原处")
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
                                            StatusTagPill(text: record.operationType, tone: .accent)
                                        }
                                        Text("\(Self.dateFormatter.string(from: record.timestamp))  ·  共移入废纸篓 \(record.entries.count) 项")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }

                                    Spacer()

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
    }
}
