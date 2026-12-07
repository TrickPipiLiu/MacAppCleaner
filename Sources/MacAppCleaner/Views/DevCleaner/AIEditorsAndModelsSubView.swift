import SwiftUI
import AppKit

// MARK: - 子工作台 D：AI 编辑器多版本旧插件去重 + 本地大模型巡检 (Cursor / VS Code / Ollama / HuggingFace / LM Studio)

struct AIEditorsAndModelsSubView: View {
    @ObservedObject var store: DevCleanerStore

    private var effectiveSelection: (count: Int, totalBytes: Int64) {
        guard let snap = store.aiEditorModelSnapshot else { return (0, 0) }
        return AIEditorAndModelScanner.calculateEffectiveSelectedBytes(for: snap)
    }

    var body: some View {
        let snap = store.aiEditorModelSnapshot
        let editorItems = snap?.editorItems ?? []
        let modelItems = snap?.modelEntries ?? []
        let editorTotalBytes = editorItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let modelTotalBytes = modelItems.reduce(Int64(0)) { $0 + $1.displaySizeBytes }

        VStack(spacing: 0) {
            // 顶部快捷操作栏
            HStack(spacing: 10) {
                Label("自动去重 Cursor / VS Code / Windsurf 旧插件并巡检本地大模型", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(0)

                HStack(spacing: 8) {
                    Button("仅选旧插件与碎片") {
                        store.selectSafeAIItemsOnly()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(editorItems.isEmpty && modelItems.isEmpty)

                    Button("取消全选") {
                        store.deselectAllAIItems()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(editorItems.isEmpty && modelItems.isEmpty)

                    Button {
                        Task { await store.runAIEditorAndModelsScan() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(store.isScanningAIModels ? "扫描中..." : "刷新巡检")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isScanningAIModels)
                }
                .layoutPriority(2)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if store.isScanningAIModels {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在扫描 AI 编辑器多版本插件目录与本地大模型权重清单...")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("自动锁定最新活跃插件、MCP 配置、HuggingFace Token 与 Ollama 私钥凭证")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let snap, editorItems.isEmpty && modelItems.isEmpty {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(AppTheme.sage.opacity(0.12))
                            .frame(width: 58, height: 58)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(AppTheme.sage)
                    }
                    Text("AI 编辑器与模型目录非常整洁")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("已自动保护 \(snap.protectedActiveCount) 个当前最新版插件，未检测到历史残留旧版本插件或本地大模型堆积。")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        // 三联统计概览卡片
                        HStack(spacing: 14) {
                            MetricSummaryCard(
                                title: "AI 编辑器冗余旧插件与缓存",
                                value: ByteFormatter.string(from: editorTotalBytes),
                                subtitle: "发现 \(editorItems.count) 项可回收 · 已保护 \(snap?.protectedActiveCount ?? 0) 个最新插件",
                                icon: "puzzlepiece.extension.fill",
                                tone: .emerald
                            )

                            MetricSummaryCard(
                                title: "本地大模型与权重总占用",
                                value: ByteFormatter.string(from: modelTotalBytes),
                                subtitle: "共发现 \(modelItems.count) 个模型 / 权重块（完整模型默认不勾选）",
                                icon: "brain.head.profile",
                                tone: .accent
                            )

                            MetricSummaryCard(
                                title: "当前已勾选实际释放",
                                value: ByteFormatter.string(from: effectiveSelection.totalBytes),
                                subtitle: "已自动扣除未选 Ollama 模型共享的底层权重",
                                icon: "sparkles.rectangle.stack.fill",
                                tone: effectiveSelection.count > 0 ? .ocean : .slate
                            )
                        }

                        // 区块 1：AI 编辑器多版本旧插件与 VSIX 安装包缓存
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.sage)
                                Text("AI 编辑器多版本冗余旧插件与安装缓存（Cursor / VS Code / Windsurf / Trae）")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                StatusTagPill(text: "推荐安全清理", tone: .emerald)
                                Spacer()
                            }

                            if editorItems.isEmpty {
                                HStack(spacing: 10) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 15))
                                        .foregroundStyle(AppTheme.sage)
                                    Text("未发现重复残留的旧版本插件或 VSIX 安装包缓存（已自动保护所有当前最新版插件与 MCP 配置）。")
                                        .font(.system(size: 12))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .elevatedCard(padding: 14, cornerRadius: 12)
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(Array(editorItems.enumerated()), id: \.element.id) { idx, item in
                                        HStack(spacing: 12) {
                                            CheckToggleBox(isChecked: item.isSelected) {
                                                store.toggleAIEditorItemSelection(id: item.id)
                                            }

                                            VStack(alignment: .leading, spacing: 4) {
                                                HStack(spacing: 7) {
                                                    Text(item.title)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    StatusTagPill(text: item.kind.rawValue, tone: .emerald)
                                                    if item.isEditorRunning {
                                                        StatusTagPill(text: "\(item.editorName) 运行中", icon: "bolt.fill", tone: .amber)
                                                    }
                                                }
                                                Text(item.path)
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textTertiary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Text(item.subtitle)
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(AppTheme.textSecondary)
                                            }

                                            Spacer(minLength: 10)

                                            Text(ByteFormatter.string(from: item.sizeBytes))
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textPrimary)

                                            FinderRevealButton(path: item.path)
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)

                                        if idx < editorItems.count - 1 {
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

                        // 区块 2：本地大模型与悬空权重块（Ollama / HuggingFace Hub / LM Studio）
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "brain.head.profile")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.brand)
                                Text("本地大模型与悬空权重巡检（Ollama / HuggingFace Hub / LM Studio）")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                StatusTagPill(text: "完整模型默认不勾选 · 支持一键放回", tone: .ocean)
                                Spacer()
                            }

                            if modelItems.isEmpty {
                                HStack(spacing: 10) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 15))
                                        .foregroundStyle(AppTheme.textTertiary)
                                    Text("当前本机未在 ~/.ollama、~/.cache/huggingface 或 LM Studio 目录检测到本地大模型文件。")
                                        .font(.system(size: 12))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .elevatedCard(padding: 14, cornerRadius: 12)
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(Array(modelItems.enumerated()), id: \.element.id) { idx, model in
                                        HStack(spacing: 12) {
                                            CheckToggleBox(isChecked: model.isSelected) {
                                                store.toggleLocalAIModelSelection(id: model.id)
                                            }

                                            VStack(alignment: .leading, spacing: 4) {
                                                HStack(spacing: 7) {
                                                    Text(model.modelName)
                                                        .font(.system(size: 13, weight: .bold))
                                                        .foregroundStyle(AppTheme.textPrimary)

                                                    StatusTagPill(
                                                        text: model.provider.rawValue,
                                                        icon: model.provider.icon,
                                                        tone: .accent
                                                    )

                                                    if model.isOrphanPartialBlob {
                                                        StatusTagPill(text: "拉取中断残留 · 推荐清理", tone: .emerald)
                                                    } else if model.idleDays >= 30 {
                                                        StatusTagPill(text: "已闲置 \(model.idleDays) 天", tone: .amber)
                                                    } else {
                                                        StatusTagPill(
                                                            text: model.idleDays == 0 ? "近期使用" : "\(model.idleDays) 天前更新",
                                                            tone: .slate
                                                        )
                                                    }

                                                    if model.sharedLayerCount > 0 {
                                                        StatusTagPill(text: "含 \(model.sharedLayerCount) 个共享层自动保护", icon: "link", tone: .emerald)
                                                    }
                                                }

                                                Text(model.primaryURL.path)
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textTertiary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)

                                                Text(model.detailSubtitle)
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(AppTheme.textSecondary)
                                            }

                                            Spacer(minLength: 10)

                                            VStack(alignment: .trailing, spacing: 2) {
                                                Text(ByteFormatter.string(from: model.displaySizeBytes))
                                                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                                    .monospacedDigit()
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                if model.sharedLayerCount > 0 && model.exclusiveBytes < model.logicalBytes {
                                                    Text("独占 \(ByteFormatter.string(from: model.exclusiveBytes))")
                                                        .font(.system(size: 10.5))
                                                        .monospacedDigit()
                                                        .foregroundStyle(AppTheme.textTertiary)
                                                }
                                            }

                                            FinderRevealButton(path: model.primaryURL.path)
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)

                                        if idx < modelItems.count - 1 {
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
                    .padding(24)
                }
            }

            StickyActionFooter(
                safetyHint: "自动锁定最新活跃插件、MCP 密钥与跨模型共享层；移入废纸篓后均可在「清理审计日志」一键放回原处",
                selectedCount: effectiveSelection.count,
                selectedBytes: effectiveSelection.totalBytes,
                buttonTitle: store.isExecutingCleanup ? "正在移入废纸篓..." : "移入废纸篓释放空间",
                isProcessing: store.isExecutingCleanup
            ) {
                store.showAIModelsTrashConfirm = true
            }
        }
        .task {
            if !store.hasScannedAIModelsOnce && !store.isScanningAIModels {
                await store.runAIEditorAndModelsScan()
            }
        }
        .confirmationDialog(
            "确认将已勾选的 \(effectiveSelection.count) 项旧版插件或模型文件移入废纸篓？",
            isPresented: $store.showAIModelsTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（释放 \(ByteFormatter.string(from: effectiveSelection.totalBytes))）", role: .destructive) {
                Task { await store.executeSelectedAIItemsCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("与其他保留 Ollama 模型共享的底层权重块将自动保留不删除；所有移入废纸篓的条目均可随时在「清理审计日志」一键原位还原。")
        }
    }
}
