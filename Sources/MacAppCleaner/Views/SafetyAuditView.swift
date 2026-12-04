import SwiftUI
import AppKit

struct SafetyAuditView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "checkmark.shield.fill",
                iconTone: (viewModel.safetyAuditReport?.allPassed ?? true) ? .emerald : .crimson,
                title: "双向安全边界自检中心",
                subtitle: "采用「正向作用域白名单准入 + 系统核心禁区黑名单」双层铁闸，实时校验防越界与防误删规则"
            ) {
                Button {
                    Task { await viewModel.runSafetySelfAudit() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.shield.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(viewModel.isRunningSafetyAudit ? "正在执行自检..." : "重新运行全部自检")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(viewModel.isRunningSafetyAudit)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 顶部三列指标汇总卡片
                    if let report = viewModel.safetyAuditReport {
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
                                text: $viewModel.customAuditProbePath
                            )
                            .onSubmit {
                                viewModel.evaluateCustomProbePath()
                            }

                            Button("浏览选路径...") {
                                viewModel.pickCustomProbePathViaPanel()
                            }
                            .buttonStyle(SubtleSecondaryButtonStyle())

                            Button("测试判定") {
                                viewModel.evaluateCustomProbePath()
                            }
                            .buttonStyle(BrandPrimaryButtonStyle())
                            .disabled(viewModel.customAuditProbePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if let probe = viewModel.customAuditProbeResult {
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

                    // 五大防御域分组卡片
                    if let report = viewModel.safetyAuditReport {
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
                    } else if viewModel.isRunningSafetyAudit {
                        VStack(spacing: 14) {
                            ProgressView()
                                .controlSize(.large)
                            Text("正在运行全部 53 项双向防越界规则与动态夹具校验...")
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
        .task {
            if viewModel.safetyAuditReport == nil {
                await viewModel.runSafetySelfAudit()
            }
        }
    }
}
