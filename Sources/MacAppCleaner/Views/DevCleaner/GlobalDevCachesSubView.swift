import SwiftUI
import AppKit

// MARK: - 子工作台 A：全局工具与包管理器缓存

struct GlobalDevCachesSubView: View {
    @ObservedObject var store: DevCleanerStore

    private var selectedItems: [DevCacheItem] {
        store.devCacheItems.filter(\.isSelected)
    }

    private var selectedTotalBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var allDetectedBytes: Int64 {
        store.devCacheItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 二级生态筛选胶囊栏 + 快捷按钮
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        FilterStatPill(
                            title: "全部生态",
                            icon: "square.stack.3d.up.fill",
                            bytes: allDetectedBytes,
                            isActive: store.devCacheEcosystemFilter == nil
                        ) {
                            store.devCacheEcosystemFilter = nil
                        }

                        ForEach(DevCacheEcosystem.allCases) { eco in
                            FilterStatPill(
                                title: eco.rawValue,
                                icon: eco.icon,
                                bytes: store.totalBytes(for: eco),
                                isActive: store.devCacheEcosystemFilter == eco
                            ) {
                                store.devCacheEcosystemFilter = (store.devCacheEcosystemFilter == eco) ? nil : eco
                            }
                        }
                    }
                }

                Spacer(minLength: 8)

                let recommendedIDs = Set(
                    store.devCacheItems
                        .filter { $0.safetyTier == .safeReclaim && !$0.isHostToolRunning }
                        .map(\.id)
                )
                let currentSelectedIDs = Set(selectedItems.map(\.id))

                SelectionPresetChip(
                    title: "推荐勾选",
                    activeTitle: "已按推荐勾选",
                    count: recommendedIDs.count,
                    isActive: !recommendedIDs.isEmpty && currentSelectedIDs == recommendedIDs,
                    isDisabled: recommendedIDs.isEmpty
                ) {
                    store.selectSafeDevCachesOnly()
                }
                .help("仅勾选安全可回收且宿主工具未运行的开发缓存")

                Button("取消全选") {
                    store.deselectAllDevCaches()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(selectedItems.isEmpty)

                Button {
                    Task { await store.runDevCachesScan() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("刷新")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(store.isScanningDevCaches)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if !store.protectedJetBrainsNotes.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppTheme.sage)
                    Text("已自动锁定保护本机最新活跃 IDE 插件与设置目录：\(store.protectedJetBrainsNotes.joined(separator: "  ·  "))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 9)
                .background(AppTheme.sage.opacity(0.08))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(AppTheme.sage.opacity(0.18))
                        .frame(height: 1)
                }
            }

            if store.isScanningDevCaches {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在深度检索 JetBrains 多版本目录、SwiftPM、CocoaPods、Homebrew 与 npm 缓存体积...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.filteredDevCacheItems.isEmpty {
                ContentUnavailableView {
                    Label(
                        store.hasScannedDevCachesOnce ? "当前生态下非常干净，无缓存堆积" : "准备扫描开发者全局缓存",
                        systemImage: "wrench.and.screwdriver"
                    )
                } description: {
                    Text("自动锁定保护 ~/.npmrc、~/Library/org.swift.swiftpm 与当前最新版 Rider 配置目录。")
                } actions: {
                    if !store.hasScannedDevCachesOnce {
                        Button("立即扫描全局缓存") {
                            Task { await store.runDevCachesScan() }
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                    } else if store.devCacheEcosystemFilter != nil {
                        Button("查看全部生态") {
                            store.devCacheEcosystemFilter = nil
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(DevCacheEcosystem.allCases) { eco in
                            let groupItems = store.filteredDevCacheItems.filter { $0.ecosystem == eco }
                            if !groupItems.isEmpty {
                                let ecoTotal = groupItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Image(systemName: eco.icon)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(AppTheme.brand)
                                        Text(eco.rawValue)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        StatusTagPill(text: ByteFormatter.string(from: ecoTotal), tone: .accent)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 4)

                                    VStack(spacing: 0) {
                                        ForEach(Array(groupItems.enumerated()), id: \.element.id) { idx, item in
                                            DevCacheRowView(item: item) {
                                                store.toggleDevCacheSelection(id: item.id)
                                            }
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 12)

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

            StickyActionFooter(
                safetyHint: "完整保留 ~/.npmrc、~/.nuget/packages、/opt/homebrew 及最新 IDE 配置；勾选项安全移入废纸篓",
                selectedCount: selectedItems.count,
                selectedBytes: selectedTotalBytes,
                buttonTitle: store.isExecutingCleanup ? "正在移入废纸篓..." : "移入废纸篓释放空间",
                isProcessing: store.isExecutingCleanup
            ) {
                store.showDevCachesConfirm = true
            }
        }
        .task {
            if !store.hasScannedDevCachesOnce {
                await store.runDevCachesScan()
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedItems.count) 项开发者缓存移入废纸篓？",
            isPresented: $store.showDevCachesConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（预计释放 \(ByteFormatter.string(from: selectedTotalBytes))）", role: .destructive) {
                Task { await store.executeSelectedDevCachesCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有缓存目录均移入系统废纸篓并记录审计路径，不会删除任何源代码、环境变量或私有源登录凭证。")
        }
    }
}
