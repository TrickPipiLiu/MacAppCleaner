import SwiftUI
import AppKit

/// 主界面轻量内联更新状态条：覆盖下载进度、校验中、就绪一键重启、已是最新与失败重试
struct UpdateStatusInlineBanner: View {
    @ObservedObject var updater: AppUpdateChecker

    var body: some View {
        switch updater.status {
        case .idle, .checking:
            EmptyView()

        case .upToDate(let version):
            bannerShell(tint: AppTheme.sage) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.sage)

                Text("当前已是最新版本 v\(version)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer(minLength: 8)
            }

        case .available(let release):
            bannerShell(tint: AppTheme.brand) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.brand)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("发现新版本 v\(release.version)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(
                        updater.canSelfReplaceCurrentBundle && release.hasCompleteTrustedAutoInstallAssets
                            ? "点击后将在后台下载、校验 SHA-256 与代码签名，就绪后由你手动点击重启。"
                            : "当前环境不支持原地替换或缺少完整校验资产，可前往 GitHub Releases 手动下载。"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button("跳过此版本") {
                    updater.skipVersion(release.version)
                }
                .buttonStyle(SubtleSecondaryButtonStyle())

                if updater.canSelfReplaceCurrentBundle && release.hasCompleteTrustedAutoInstallAssets {
                    Button("下载更新") {
                        updater.downloadAndStage(release, silent: false)
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                } else {
                    Button("前往发布页") {
                        NSWorkspace.shared.open(release.htmlURL)
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                }

                dismissButton
            }

        case .downloading(let release, let progress, let silent):
            if silent {
                EmptyView()
            } else {
                bannerShell(tint: AppTheme.brand) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.brand)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("正在下载新版本 v\(release.version)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.brand)
                        }
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .tint(AppTheme.brand)
                            .frame(maxWidth: 320)
                    }

                    Spacer(minLength: 8)

                    Button("取消") {
                        updater.cancelActiveDownload()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                }
            }

        case .verifying(let release, let stage, let silent):
            if silent {
                EmptyView()
            } else {
                bannerShell(tint: AppTheme.brand) {
                    ProgressView()
                        .controlSize(.small)

                    Text("正在校验新版本 v\(release.version)（\(stage)）…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)

                    Spacer(minLength: 8)
                }
            }

        case .readyToRestart(let release):
            bannerShell(tint: AppTheme.sage) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.sage)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("新版本 v\(release.version) 已就绪")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("已完成 SHA-256 与代码签名校验，点击立即完成原子替换并重启。")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button("稍后") {
                    updater.dismissInlineBanner()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())

                Button("立即重启更新") {
                    updater.applyStagedUpdateAndRestart()
                }
                .buttonStyle(BrandPrimaryButtonStyle())
            }

        case .installing(let version):
            bannerShell(tint: AppTheme.brand) {
                ProgressView()
                    .controlSize(.small)

                Text("正在复核签名并重启升级至 v\(version)…")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer(minLength: 8)
            }

        case .failed(let message, let release):
            bannerShell(tint: AppTheme.ochre) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.ochre)

                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)

                Spacer(minLength: 8)

                if let release {
                    Button("打开发布页") {
                        NSWorkspace.shared.open(release.htmlURL)
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                }

                Button("重试") {
                    if let release {
                        updater.downloadAndStage(release, silent: false)
                    } else {
                        updater.checkForUpdatesManually()
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())

                dismissButton
            }
        }
    }

    private var dismissButton: some View {
        Button {
            updater.dismissInlineBanner()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("收起更新提示")
    }

    private func bannerShell<Content: View>(
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            content()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)
        .background(tint.opacity(0.08))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(tint.opacity(0.22))
                .frame(height: 1)
        }
    }
}
