import SwiftUI
import AppKit

struct SafetyAuditView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var store: SystemToolboxStore

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.store = viewModel.toolboxStore
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "checkmark.shield.fill",
                iconTone: (store.safetyAuditReport?.allPassed ?? true) ? .emerald : .crimson,
                title: "双向安全边界自检中心",
                subtitle: "双向白名单与禁区黑名单实时干跑校验"
            ) {
                Button {
                    Task { await store.runSafetySelfAudit() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.shield.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(store.isRunningSafetyAudit ? "正在执行自检..." : "重新运行全部自检")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(store.isRunningSafetyAudit)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 顶部三列指标汇总卡片
                    if let report = store.safetyAuditReport {
                        HStack(spacing: 14) {
                            MetricSummaryCard(
                                title: "安全边界自检通过率",
                                value: "\(report.passedCount) / \(report.totalCount)",
                                subtitle: report.allPassed ? "全部防越界断言 100% 通过" : "存在 \(report.failedCount) 项异常",
                                icon: report.allPassed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                                tone: report.allPassed ? .emerald : .crimson
                            )
                            MetricSummaryCard(
                                title: "双向隔离保护机制",
                                value: "白名单 + 黑名单",
                                subtitle: "零网络请求 · 零 rm 物理删除",
                                icon: "lock.shield.fill",
                                tone: .ocean
                            )
                            MetricSummaryCard(
                                title: "最近一次动态检测耗时",
                                value: "\(report.durationMilliseconds) ms",
                                subtitle: "执行于 \(Self.timeFormatter.string(from: report.executedAt))（测完即焚）",
                                icon: "gauge.with.dots.needle.67percent",
                                tone: .accent
                            )
                        }
                    }

                    // 零副作用「自定义路径防越界沙盒模拟器」卡片
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(AppTheme.brand)
                            Text("自定义路径防越界模拟器（纯只读干跑测试，绝不修改任何文件）")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                        }

                        HStack(spacing: 10) {
                            ModernSearchField(
                                placeholder: "输入任意路径测试边界，例如 /System/Library、~/Documents/合同.pdf 或 ~/Library/Caches/Homebrew",
                                text: $store.customAuditProbePath
                            )
                            .onSubmit {
                                store.evaluateCustomProbePath()
                            }

                            Button("浏览选路径...") {
                                store.pickCustomProbePathViaPanel()
                            }
                            .buttonStyle(SubtleSecondaryButtonStyle())

                            Button("测试判定") {
                                store.evaluateCustomProbePath()
                            }
                            .buttonStyle(BrandPrimaryButtonStyle())
                            .disabled(store.customAuditProbePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if let probe = store.customAuditProbeResult {
                            let toneColor = probe.isBlocked ? AppTheme.ochre : AppTheme.sage
                            HStack(spacing: 10) {
                                Image(systemName: probe.isBlocked ? "hand.raised.fill" : "checkmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(toneColor)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(probe.isBlocked ? "硬性拦截保护（禁止清理）" : "位于受控白名单作用域内（允许作为清理候选）")
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundStyle(toneColor)
                                    Text(probe.detail)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(toneColor.opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(toneColor.opacity(0.20), lineWidth: 1)
                            }
                        }
                    }
                    .elevatedCard(padding: 16, cornerRadius: 14)

                    // 个人永久忽略白名单管理卡片
                    UserIgnoredAllowlistCard(viewModel: viewModel)

                    // 五大防御域分组卡片
                    if let report = store.safetyAuditReport {
                        ForEach(SafetyAuditDomain.allCases) { domain in
                            let items = report.entries.filter { $0.domain == domain }
                            if !items.isEmpty {
                                let domainPassed = items.filter(\.passed).count
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Image(systemName: domain.icon)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(AppTheme.brand)
                                        Text(domain.rawValue)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        StatusTagPill(
                                            text: "\(domainPassed) / \(items.count) 通过",
                                            tone: domainPassed == items.count ? .emerald : .crimson
                                        )
                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)

                                    VStack(spacing: 0) {
                                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                            HStack(spacing: 12) {
                                                Image(systemName: item.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                                    .font(.system(size: 15.5))
                                                    .foregroundStyle(item.passed ? AppTheme.sage : AppTheme.danger)

                                                VStack(alignment: .leading, spacing: 3) {
                                                    HStack(spacing: 8) {
                                                        Text(item.title)
                                                            .font(.system(size: 13, weight: .semibold))
                                                            .foregroundStyle(AppTheme.textPrimary)
                                                        StatusTagPill(text: item.expectedOutcome, tone: .slate)
                                                    }
                                                    Text("测试目标：\(item.targetDescription)")
                                                        .font(.system(size: 11, design: .monospaced))
                                                        .foregroundStyle(AppTheme.textTertiary)
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                    Text(item.actualDetail)
                                                        .font(.system(size: 11.5))
                                                        .foregroundStyle(item.passed ? AppTheme.textSecondary : AppTheme.danger)
                                                }
                                                Spacer()
                                            }
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 11)

                                            if idx < items.count - 1 {
                                                Rectangle()
                                                    .fill(AppTheme.dividerLine)
                                                    .frame(height: 1)
                                                    .padding(.leading, 44)
                                            }
                                        }
                                    }
                                    .elevatedCard(padding: 0, cornerRadius: 12)
                                }
                            }
                        }
                    } else if store.isRunningSafetyAudit {
                        VStack(spacing: 14) {
                            ProgressView()
                                .controlSize(.large)
                            Text("正在运行全部双向防越界规则与动态夹具校验...")
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                }
                .padding(24)
            }
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog(
            "确认清空全部个人忽略白名单？",
            isPresented: $viewModel.showClearIgnoredListConfirm,
            titleVisibility: .visible
        ) {
            Button("清空忽略列表（恢复扫描显示）", role: .destructive) {
                viewModel.clearAllIgnoredEntries()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空不会删除硬盘上的任何文件，仅让曾被隐藏的应用或缓存目录恢复出现在扫描列表中。")
        }
        .task {
            if store.safetyAuditReport == nil {
                await store.runSafetySelfAudit()
            }
        }
    }
}

private struct UserIgnoredAllowlistCard: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "eye.slash.circle.fill")
                    .font(.system(size: 15.5))
                    .foregroundStyle(AppTheme.brand)
                Text("个人永久忽略白名单（豁免保护列表）")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                StatusTagPill(
                    text: viewModel.ignoredEntries.isEmpty ? "暂未添加" : "已保护 \(viewModel.ignoredEntries.count) 项",
                    tone: viewModel.ignoredEntries.isEmpty ? .slate : .accent
                )

                Spacer()

                if !viewModel.ignoredEntries.isEmpty {
                    Button("清空全部") {
                        viewModel.showClearIgnoredListConfirm = true
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                }
            }

            if viewModel.ignoredEntries.isEmpty {
                Text("在「应用连根卸载」「日常垃圾清理」或「孤儿残留清理」中点击条目的眼睛斜杠图标（或右键菜单），即可将想要长期保留的应用、词库或存档加入此处永久免打扰。")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.ignoredEntries.enumerated()), id: \.element.id) { idx, entry in
                        HStack(spacing: 12) {
                            Image(systemName: entry.kind.icon)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.brand)
                                .frame(width: 28, height: 28)
                                .background(AppTheme.brand.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                            VStack(alignment: .leading, spacing: 2.5) {
                                HStack(spacing: 7) {
                                    Text(entry.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    StatusTagPill(text: entry.kind.rawValue, tone: .slate)
                                }

                                Text(entry.displaySubtitle)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(AppTheme.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: 8)

                            if let path = entry.canonicalPath, FileManager.default.fileExists(atPath: path) {
                                FinderRevealButton(path: path, tooltip: "在访达中定位该豁免项")
                            }

                            Button("恢复显示") {
                                viewModel.removeIgnoredEntry(entry)
                            }
                            .buttonStyle(SubtleSecondaryButtonStyle())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)

                        if idx < viewModel.ignoredEntries.count - 1 {
                            Rectangle()
                                .fill(AppTheme.dividerLine)
                                .frame(height: 1)
                                .padding(.leading, 48)
                        }
                    }
                }
                .background(AppTheme.subtleFill.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .elevatedCard(padding: 16, cornerRadius: 14)
    }
}
