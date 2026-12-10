import SwiftUI

struct DaemonAndReceiptView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var store: DaemonAndReceiptStore

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.store = viewModel.daemonAndReceiptStore
    }

    private var selectedEntries: [SystemServiceEntry] {
        store.serviceEntries.filter(\.isSelected)
    }

    private var selectedTotalBytes: Int64 {
        selectedEntries.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "gearshape.2.fill",
                iconTone: .ocean,
                title: "系统级后台服务与 .pkg 安装收据巡检",
                subtitle: "检视第三方自启服务与收据，清理前自动停服"
            ) {
                HStack(spacing: 10) {
                    Button("一键勾选失效启动项") {
                        store.selectOnlyBrokenServices()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(store.serviceEntries.isEmpty)

                    Button {
                        Task { await store.runSystemServicesScan() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("刷新巡检")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(store.isScanningServices)
                }
            }

            // 二级定制对齐过滤标签条 + 搜索框（告别拥挤挤压的原生 Segmented Picker）
            HStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    SegmentedTabStrip(
                        items: ServiceFilterMode.allCases,
                        selection: $store.serviceFilter,
                        titleProvider: \.rawValue
                    )
                }

                Spacer(minLength: 8)

                Toggle("锁定保护在用软件正常服务", isOn: $store.lockHealthyActiveServices)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(AppTheme.sage)
                    .fixedSize(horizontal: true, vertical: false)

                ModernSearchField(
                    placeholder: "搜索服务 Label...",
                    text: $store.serviceSearchQuery,
                    width: 175
                )
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if store.isScanningServices {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在扫描第三方守护服务、特权助手与安装收据...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.filteredServiceEntries.isEmpty {
                ContentUnavailableView(
                    store.hasScannedServicesOnce ? "当前筛选条件下无匹配项" : "正在加载后台服务巡检结果",
                    systemImage: "gearshape.2",
                    description: Text("已自动排除所有 com.apple.* 原生系统守护进程")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.filteredServiceEntries) { entry in
                            let isProtectedHealthy = (store.lockHealthyActiveServices && !entry.isOrphaned)
                            HStack(spacing: 14) {
                                CheckToggleBox(
                                    isChecked: entry.isSelected,
                                    isLocked: isProtectedHealthy
                                ) {
                                    store.toggleServiceEntrySelection(id: entry.id)
                                }

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        Text(entry.label)
                                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)

                                        StatusTagPill(text: entry.kind.rawValue, tone: .slate)

                                        if !entry.executableExists {
                                            StatusTagPill(text: "目标程序已丢失（失效孤儿）", icon: "xmark.octagon.fill", tone: .crimson)
                                        } else if let appName = entry.matchedAppName {
                                            StatusTagPill(text: "所属：\(appName)", icon: "checkmark.circle.fill", tone: .emerald)
                                        } else {
                                            StatusTagPill(text: "未关联可见 .app", tone: .amber)
                                        }

                                        if entry.requiresAdmin {
                                            StatusTagPill(text: "系统级", icon: "lock.fill", tone: .amber)
                                        }
                                    }

                                    Text("配置文件：\(entry.fileURL.path)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(AppTheme.textTertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    if let exec = entry.targetExecutablePath, !exec.isEmpty {
                                        Text("指向目标：\(exec)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(entry.executableExists ? AppTheme.textSecondary : AppTheme.danger)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }

                                Spacer(minLength: 10)

                                Text(ByteFormatter.string(from: entry.sizeBytes))
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textPrimary)

                                FinderRevealButton(path: entry.fileURL.path, tooltip: "在访达中定位配置文件")
                            }
                            .elevatedCard(padding: 14, cornerRadius: 12)
                        }
                    }
                    .padding(24)
                }
            }

            StickyActionFooter(
                safetyHint: "清理系统级守护进程前将自动执行 launchctl bootout 停服，并通过 chown -Rh 安全移入废纸篓",
                selectedCount: selectedEntries.count,
                selectedBytes: selectedTotalBytes,
                buttonTitle: viewModel.isExecutingCleanup ? "正在停止服务并移入废纸篓..." : "停止服务并移入废纸篓",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                store.showServicesConfirm = true
            }
        }
        .background(AppTheme.canvasBackground)
        .task {
            if !store.hasScannedServicesOnce {
                await store.runSystemServicesScan()
            }
        }
        .confirmationDialog(
            "确认停止并移除选中的 \(selectedEntries.count) 项后台服务或安装收据？",
            isPresented: $store.showServicesConfirm,
            titleVisibility: .visible
        ) {
            Button("停止服务并移入废纸篓 (\(ByteFormatter.string(from: selectedTotalBytes)))", role: .destructive) {
                Task { await store.executeSelectedServicesCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("若勾选了正在使用的应用守护进程，可能导致该应用部分功能异常；建议优先清理已卸载软件留下的孤儿项。")
        }
    }
}
