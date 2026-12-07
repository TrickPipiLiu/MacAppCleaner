import SwiftUI
import AppKit

struct DevCacheCleanerView: View {
    @ObservedObject private var store: DevCleanerStore

    init(viewModel: AppViewModel) {
        self.store = viewModel.devCleanerStore
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "wrench.and.screwdriver.fill",
                iconTone: .accent,
                title: "开发者缓存与 AI 工程瘦身",
                subtitle: "清理 IDE 缓存、构建产物、模拟器与 AI 模型"
            ) {
                SegmentedTabStrip(
                    items: DevModuleSubTab.allCases,
                    selection: $store.devSubTab,
                    titleProvider: \.rawValue
                )
            }

            switch store.devSubTab {
            case .globalCaches:
                GlobalDevCachesSubView(store: store)
            case .projectArtifacts:
                StaleProjectArtifactsSubView(store: store)
            case .simulatorsAndDocker:
                SimulatorsAndDockerSubView(store: store)
            case .aiEditorsAndModels:
                AIEditorsAndModelsSubView(store: store)
            }
        }
        .background(AppTheme.canvasBackground)
    }
}


// MARK: - 开发者工作台专用子组件

struct FilterStatPill: View {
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

struct DevCacheRowView: View {
    let item: DevCacheItem
    let onToggle: () -> Void

    private var tierTone: SemanticTone {
        switch item.safetyTier {
        case .safeReclaim: return .emerald
        case .currentVersionIndex: return .ocean
        case .legacySupportConfig: return .amber
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            CheckToggleBox(isChecked: item.isSelected, action: onToggle)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)

                    StatusTagPill(text: item.safetyTier.rawValue, tone: tierTone)

                    if item.isHostToolRunning {
                        StatusTagPill(text: "IDE 运行中", icon: "bolt.fill", tone: .amber)
                    }
                }

                Text(item.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(item.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(item.safetyTier == .legacySupportConfig ? AppTheme.ochre : AppTheme.textSecondary)
            }

            Spacer(minLength: 12)

            Text(ByteFormatter.string(from: item.sizeBytes))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)

            FinderRevealButton(path: item.path, tooltip: "在访达中查看该缓存目录")
        }
    }
}
