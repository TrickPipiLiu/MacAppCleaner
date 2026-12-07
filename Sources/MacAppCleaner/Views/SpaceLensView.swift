import SwiftUI
import AppKit

/// 磁盘空间透视雷达调色板（8 色高辨识度低眩光光谱，严格呼应圆环扇区与右侧占比条）
private enum SpaceLensPalette {
    static let colors: [Color] = [
        Color(red: 0.216, green: 0.388, blue: 0.922), // 皇家靛蓝
        Color(red: 0.086, green: 0.620, blue: 0.788), // 冰川青蓝
        Color(red: 0.090, green: 0.612, blue: 0.447), // 松石翠绿
        Color(red: 0.855, green: 0.525, blue: 0.094), // 琥珀暖金
        Color(red: 0.486, green: 0.345, blue: 0.886), // 星云紫罗兰
        Color(red: 0.851, green: 0.298, blue: 0.420), // 珊瑚玫红
        Color(red: 0.165, green: 0.494, blue: 0.698), // 深海钢蓝
        Color(red: 0.455, green: 0.514, blue: 0.608)  // 岩灰汇总色
    ]

    static func color(at index: Int, isTailSummary: Bool = false) -> Color {
        if isTailSummary {
            return colors[colors.count - 1]
        }
        return colors[index % (colors.count - 1)]
    }
}

/// 环形扇区数据模型
private struct SpaceLensDonutSlice: Identifiable {
    let id: String
    let index: Int
    let label: String
    let sizeBytes: Int64
    let shareRatio: Double
    let startFraction: Double
    let endFraction: Double
    let color: Color
    let node: SpaceLensNode?
}

/// 真实几何闭合环形扇区 Shape（支持像素级精准点击命中与选中微浮起动效）
private struct DonutArcSegmentShape: Shape {
    let startFraction: Double
    let endFraction: Double
    let innerRadiusRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        let span = max(0.0, min(0.9992, endFraction - startFraction))
        guard span > 0.0005 else { return Path() }

        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outerRadius = min(rect.width, rect.height) * 0.5
        let innerRadius = outerRadius * innerRadiusRatio

        let startDeg = -90.0 + startFraction * 360.0
        let endDeg = -90.0 + (startFraction + span) * 360.0
        let startAngle = Angle(degrees: startDeg)
        let endAngle = Angle(degrees: endDeg)

        var p = Path()
        p.addArc(
            center: center,
            radius: outerRadius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        p.addArc(
            center: center,
            radius: innerRadius,
            startAngle: endAngle,
            endAngle: startAngle,
            clockwise: true
        )
        p.closeSubpath()
        return p
    }
}

/// 第 3 步核心视图：磁盘空间透视雷达（类 DaisyDisk 交互式占比圆环 + 面包屑逐层下钻 + 防呆安全锁）
struct SpaceLensView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var store: SpaceLensStore

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.store = viewModel.spaceLensStore
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "chart.pie.fill",
                iconTone: .accent,
                title: "磁盘空间透视雷达",
                subtitle: "圆环逐层下钻定位大文件夹，敏感目录自动加锁"
            ) {
                HStack(spacing: 10) {
                    Button {
                        store.pickCustomFolder()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("选择文件夹...")
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(store.isScanning)

                    Button {
                        Task {
                            await store.runScan()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(store.isScanning ? "透视扫描中..." : "重新扫描")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(store.isScanning)
                }
            }

            // 顶部一键预设扫描目标切换栏
            presetSelectorStrip

            // 主体内容区
            if store.isScanning {
                scanningProgressPlaceholder
            } else if let currentFolder = store.currentFolder {
                VStack(spacing: 0) {
                    breadcrumbNavigationBar(currentFolder: currentFolder)

                    if store.skippedTCCProtected && !viewModel.hasFullDiskAccess {
                        HStack(spacing: 10) {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppTheme.ochre)
                            Text("为避免系统连续弹窗，已自动跳过桌面/文稿/下载/日历等隐私目录；授予「完全磁盘访问权限」后即可完整透视。")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 8)
                            Button("一键去授权") {
                                PermissionManager.openFullDiskAccessSettings()
                            }
                            .buttonStyle(SubtleSecondaryButtonStyle())
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 7)
                        .background(AppTheme.ochre.opacity(0.08))
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(AppTheme.ochre.opacity(0.18))
                                .frame(height: 1)
                        }
                    }

                    HStack(alignment: .top, spacing: 18) {
                        // 左栏：交互式圆环占比雷达 + 小白中文智能目录解读卡
                        leftRadarAndAdvisorColumn(currentFolder: currentFolder)
                            .frame(width: 312)

                        // 右栏：按体积降序排列的子目录与大文件列表（点击文件夹即下钻一层）
                        rightProportionalChildrenList(currentFolder: currentFolder)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                initialEmptyGuideView
            }
        }
        .background(AppTheme.canvasBackground)
        .confirmationDialog(
            "确认将该空间透视条目移入废纸篓？",
            isPresented: $store.showTrashConfirm,
            titleVisibility: .visible
        ) {
            if let pending = store.pendingTrashNode {
                Button("安全移入废纸篓（\(ByteFormatter.string(from: pending.sizeBytes))）", role: .destructive) {
                    Task {
                        await store.executeTrash()
                    }
                }
            }
            Button("取消", role: .cancel) {
                store.pendingTrashNode = nil
            }
        } message: {
            if let pending = store.pendingTrashNode {
                let eligibility = SpaceLensScanner.trashEligibility(for: pending)
                Text("目标：\(pending.name)\n路径：\(pending.path)\n\n\(eligibility.explanation)")
            }
        }
        .task {
            // 仅在已获得完全磁盘访问权限时才自动起扫，避免未授权时切入页面瞬间触发一连串系统权限弹窗
            if viewModel.hasFullDiskAccess && store.rootNode == nil && !store.isScanning {
                await store.runScan()
            }
        }
    }

    // MARK: - 预设目标快速切换条

    private var presetSelectorStrip: some View {
        HStack(spacing: 8) {
            Text("透视范围：")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([SpaceLensPreset.userHome, .userLibrary, .downloads, .applications], id: \.id) { preset in
                        let selected = (store.preset == preset)
                        Button {
                            store.selectPreset(preset)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: preset.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(preset.rawValue)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .foregroundStyle(selected ? AppTheme.brand : AppTheme.textSecondary)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? AppTheme.selectedCardSurface : AppTheme.cardSurface)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(selected ? AppTheme.brand.opacity(0.28) : AppTheme.borderSubtle, lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isScanning)
                    }

                    if store.preset == .custom, let customURL = store.customURL {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("自定义：\(customURL.lastPathComponent)")
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(AppTheme.brand)
                        .background(AppTheme.selectedCardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(AppTheme.brand.opacity(0.28), lineWidth: 1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(AppTheme.headerFooterSurface.opacity(0.75))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(height: 1)
        }
    }

    // MARK: - 面包屑层级导航条

    private func breadcrumbNavigationBar(currentFolder: SpaceLensNode) -> some View {
        let crumbs = store.breadcrumbNodes
        let canStepUp = crumbs.count > 1

        return HStack(spacing: 10) {
            Button {
                store.stepUpParent()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .bold))
                    Text("上一级")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .foregroundStyle(canStepUp ? AppTheme.brand : AppTheme.textTertiary)
                .background(AppTheme.cardSurface)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help("返回上一级目录（快捷键 Esc 或 ⌘[）")
            .disabled(!canStepUp)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(crumbs.enumerated()), id: \.element.id) { idx, node in
                        let isLast = (idx == crumbs.count - 1)
                        Button {
                            if !isLast {
                                store.navigateBreadcrumb(toIndex: idx)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if idx == 0 {
                                    Image(systemName: "internaldrive.fill")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                Text(node.name)
                                    .font(.system(size: 12, weight: isLast ? .bold : .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(isLast ? AppTheme.textPrimary : AppTheme.textSecondary)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isLast ? AppTheme.subtleFill : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)

                        if !isLast {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                    }
                }
            }

            Spacer()

            if store.isDrillingSubfolder {
                ProgressView()
                    .controlSize(.small)
            }

            StatusTagPill(
                text: "当前层共 \(ByteFormatter.string(from: currentFolder.sizeBytes))",
                icon: "chart.pie.fill",
                tone: .accent
            )

            FinderRevealButton(path: currentFolder.path, tooltip: "在访达中定位当前目录")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(AppTheme.cardSurface.opacity(0.65))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(height: 1)
        }
    }

    // MARK: - 左栏：圆环占比雷达图 + 小白中文目录顾问卡片

    private func leftRadarAndAdvisorColumn(currentFolder: SpaceLensNode) -> some View {
        let slices = buildDonutSlices(for: currentFolder)
        let focusedNode = store.focusedNode ?? currentFolder
        let focusedShare: Double = {
            guard currentFolder.sizeBytes > 0, focusedNode.id != currentFolder.id else { return 1.0 }
            return min(1.0, max(0.0, Double(focusedNode.sizeBytes) / Double(currentFolder.sizeBytes)))
        }()
        let advisor = SpaceLensScanner.plainLanguageExplanation(for: focusedNode)
        let eligibility = SpaceLensScanner.trashEligibility(for: focusedNode)

        return VStack(spacing: 14) {
            // 1. 交互式圆环扇区雷达卡片
            VStack(spacing: 14) {
                HStack {
                    Text("空间占用分布图")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text("点击扇区可切换焦点")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textTertiary)
                }

                ZStack {
                    Circle()
                        .stroke(AppTheme.subtleFill, lineWidth: 34)
                        .frame(width: 196, height: 196)

                    ForEach(slices) { slice in
                        let isFocused = (slice.node != nil && slice.node?.id == focusedNode.id)
                        DonutArcSegmentShape(
                            startFraction: slice.startFraction,
                            endFraction: slice.endFraction,
                            innerRadiusRatio: 0.62
                        )
                        .fill(slice.color.opacity(isFocused ? 1.0 : 0.84))
                        .scaleEffect(isFocused ? 1.035 : 1.0)
                        .shadow(color: isFocused ? slice.color.opacity(0.30) : .clear, radius: 6, y: 2)
                        .frame(width: 230, height: 230)
                        .contentShape(
                            DonutArcSegmentShape(
                                startFraction: slice.startFraction,
                                endFraction: slice.endFraction,
                                innerRadiusRatio: 0.62
                            )
                        )
                        .onTapGesture {
                            if let target = slice.node {
                                if store.focusedNodeID == target.id && target.isNavigableDirectory {
                                    store.drillInto(target)
                                } else {
                                    store.focusedNodeID = target.id
                                }
                            }
                        }
                    }

                    // 圆环中心信息舱
                    VStack(spacing: 3) {
                        Text(focusedNode.name)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 118)

                        Text(ByteFormatter.string(from: focusedNode.sizeBytes))
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.brand)

                        Text(focusedNode.id == currentFolder.id
                             ? "当前目录总计"
                             : String(format: "占当前层 %.1f%%", focusedShare * 100.0))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(AppTheme.textTertiary)

                        if focusedNode.id != currentFolder.id && focusedNode.isNavigableDirectory {
                            Button {
                                store.drillInto(focusedNode)
                            } label: {
                                Text("下钻进入 ▸")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.brand)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(AppTheme.brand.opacity(0.11))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }
                    }
                }
                .frame(height: 238)

                // 顶部占比图例摘要（最多展示前 4 大块）
                VStack(spacing: 5) {
                    ForEach(slices.prefix(4)) { slice in
                        HStack(spacing: 7) {
                            Circle()
                                .fill(slice.color)
                                .frame(width: 8, height: 8)
                            Text(slice.label)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(String(format: "%.1f%%", slice.shareRatio * 100.0))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                    }
                }
            }
            .elevatedCard(padding: 16, cornerRadius: 14)

            // 2. 小白友好的中文智能目录顾问卡片
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Image(systemName: advisor.isSafeHint ? "sparkles" : "info.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(advisor.isSafeHint ? AppTheme.sage : AppTheme.brand)
                    Text(advisor.badge)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                }

                Text(advisor.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)

                HStack(spacing: 6) {
                    Image(systemName: eligibility.canTrash ? "checkmark.shield.fill" : "lock.shield.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(eligibility.canTrash ? AppTheme.sage : AppTheme.textTertiary)
                    Text(eligibility.canTrash ? "已通过防误删校验，支持安全移入废纸篓" : "整目录受防误删保护，请继续下钻查看内部文件")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(eligibility.canTrash ? AppTheme.sage : AppTheme.textTertiary)
                }
            }
            .elevatedCard(padding: 14, cornerRadius: 14)

            Spacer(minLength: 0)
        }
    }

    // MARK: - 右栏：按体积排序的层级明细列表

    private func rightProportionalChildrenList(currentFolder: SpaceLensNode) -> some View {
        let totalParentBytes = max(1, currentFolder.sizeBytes)
        let children = currentFolder.children

        return VStack(spacing: 0) {
            HStack {
                Text("当前目录占用排行（共 \(children.count) 项）")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("点击任意文件夹即可逐层下钻")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if children.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 28))
                        .foregroundStyle(AppTheme.textTertiary)
                    Text("该目录为空或内部文件均不占用本地物理空间")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(children.enumerated()), id: \.element.id) { idx, item in
                            let color = rowSliceColor(index: idx, kind: item.kind)
                            let isFocused = (store.focusedNodeID == item.id)

                            SpaceLensItemRow(
                                node: item,
                                parentTotalBytes: totalParentBytes,
                                barColor: color,
                                isFocused: isFocused,
                                onSelectFocus: {
                                    store.focusedNodeID = item.id
                                },
                                onDrillDown: {
                                    store.drillInto(item)
                                },
                                onRequestTrash: {
                                    store.requestTrash(item)
                                }
                            )

                            if idx < children.count - 1 {
                                Rectangle()
                                    .fill(AppTheme.dividerLine)
                                    .frame(height: 1)
                                    .padding(.leading, 52)
                            }
                        }
                    }
                }
            }
        }
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.025), radius: 5, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
        }
    }

    // MARK: - 扫描进度与初始引导视图

    private var scanningProgressPlaceholder: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)

            Text("正在使用内核级 fts_open 极速构建空间透视树...")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)

            if store.progressFiles > 0 {
                Text("已物理测算 \(store.progressFiles.formatted()) 个文件  ·  累计发现 \(ByteFormatter.string(from: store.progressBytes))")
                    .font(.system(size: 12.5, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.brand)
            } else {
                Text("全程只读扫描本地物理块（自动剔除未下载的 iCloud 云端虚高占位体积）")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Button("停止扫描") {
                store.cancelScan()
            }
            .buttonStyle(SubtleSecondaryButtonStyle())
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var initialEmptyGuideView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(AppTheme.brand.opacity(0.11))
                    .frame(width: 64, height: 64)
                Image(systemName: "chart.pie.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.brand)
            }

            Text("一键透视硬盘到底被谁占满了")
                .font(.system(size: 16.5, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)

            if !viewModel.hasFullDiskAccess {
                VStack(spacing: 8) {
                    Text("当前尚未开启「完全磁盘访问权限」")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.ochre)
                    Text("为了避免 macOS 连续弹出桌面、文稿、下载、日历等隐私验证框，你可以直接「免授权零弹窗扫描」（自动跳过受保护隐私目录），或前往系统设置一次授权以透视 100% 完整空间。")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 460)
                .padding(14)
                .background(AppTheme.ochre.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(AppTheme.ochre.opacity(0.22), lineWidth: 1)
                }

                HStack(spacing: 10) {
                    Button("开始安全透视（零弹窗）") {
                        Task {
                            await store.runScan()
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())

                    Button("去系统设置一键授权") {
                        PermissionManager.openFullDiskAccessSettings()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Button("定位本应用") {
                        PermissionManager.revealCurrentApplicationInFinder()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                }
            } else {
                Text("点击上方预设范围或下方按钮，即可逐层下钻查看每个文件夹与大文件的真实占比。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(AppTheme.textSecondary)

                Button("开始透视扫描") {
                    Task {
                        await store.runScan()
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 圆环切片几何构建辅助

    private func rowSliceColor(index: Int, kind: SpaceLensNodeKind) -> Color {
        if kind == .aggregatedOthers || index >= 7 {
            return SpaceLensPalette.color(at: 7, isTailSummary: true)
        }
        return SpaceLensPalette.color(at: index)
    }

    private func buildDonutSlices(for folder: SpaceLensNode) -> [SpaceLensDonutSlice] {
        guard folder.sizeBytes > 0, !folder.children.isEmpty else { return [] }
        let total = Double(folder.sizeBytes)

        let topCount = min(7, folder.children.count)
        let headItems = Array(folder.children.prefix(topCount))
        let tailItems = folder.children.count > topCount ? Array(folder.children.dropFirst(topCount)) : []
        let tailBytes = tailItems.reduce(Int64(0)) { $0 + $1.sizeBytes }

        let totalSegments = headItems.count + (tailBytes > 0 ? 1 : 0)
        let gap = totalSegments > 1 ? 0.0045 : 0.0

        var slices: [SpaceLensDonutSlice] = []
        var cursor = 0.0

        for (idx, child) in headItems.enumerated() {
            let rawRatio = max(0.0, Double(child.sizeBytes) / total)
            let visualSpan = max(0.012, rawRatio)
            let start = cursor + gap * 0.5
            let end = min(1.0 - gap * 0.5, cursor + visualSpan - gap * 0.5)
            cursor += visualSpan

            if end > start {
                slices.append(
                    SpaceLensDonutSlice(
                        id: child.id,
                        index: idx,
                        label: child.name,
                        sizeBytes: child.sizeBytes,
                        shareRatio: rawRatio,
                        startFraction: min(0.995, start),
                        endFraction: min(0.999, end),
                        color: rowSliceColor(index: idx, kind: child.kind),
                        node: child
                    )
                )
            }
            if cursor >= 0.995 { break }
        }

        if tailBytes > 0 && cursor < 0.992 {
            let rawRatio = max(0.0, Double(tailBytes) / total)
            let start = cursor + gap * 0.5
            let end = max(start + 0.008, 1.0 - gap * 0.5)
            slices.append(
                SpaceLensDonutSlice(
                    id: "\(folder.id)/__donut_tail__",
                    index: 7,
                    label: "其余 \(tailItems.count) 项合计",
                    sizeBytes: tailBytes,
                    shareRatio: rawRatio,
                    startFraction: min(0.990, start),
                    endFraction: min(0.999, end),
                    color: SpaceLensPalette.color(at: 7, isTailSummary: true),
                    node: tailItems.first
                )
            )
        }

        return slices
    }
}

/// 右栏单行高颜值占比条目组件
private struct SpaceLensItemRow: View {
    let node: SpaceLensNode
    let parentTotalBytes: Int64
    let barColor: Color
    let isFocused: Bool
    let onSelectFocus: () -> Void
    let onDrillDown: () -> Void
    let onRequestTrash: () -> Void

    var body: some View {
        let ratio = min(1.0, max(0.0, Double(node.sizeBytes) / Double(max(1, parentTotalBytes))))
        let eligibility = SpaceLensScanner.trashEligibility(for: node)

        HStack(spacing: 12) {
            // 与左侧圆环完全同色的图例色点
            Circle()
                .fill(barColor)
                .frame(width: 9, height: 9)

            // 文件/文件夹图标
            nodeIconView
                .frame(width: 28, height: 28)

            // 名称 + 种类标签 + 比例进度条
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(node.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    kindBadge(eligibility: eligibility)

                    Spacer(minLength: 6)

                    Text(String(format: "%.1f%%", ratio * 100.0))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)

                    Text(ByteFormatter.string(from: node.sizeBytes))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(minWidth: 74, alignment: .trailing)
                }

                ProportionalVolumeBar(
                    value: node.sizeBytes,
                    maxTotal: parentTotalBytes,
                    tint: barColor
                )
            }

            // 右侧操作区：下钻 / 定位 / 安全清理或防呆锁
            HStack(spacing: 6) {
                if node.isNavigableDirectory {
                    Button(action: onDrillDown) {
                        HStack(spacing: 3) {
                            Text("下钻")
                                .font(.system(size: 11.5, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .foregroundStyle(AppTheme.brand)
                        .background(AppTheme.brand.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if node.kind == .file || node.kind == .package {
                    QuickLookPreviewButton(path: node.path, tooltip: "快速预览该条目")
                }

                if node.kind != .aggregatedOthers {
                    FinderRevealButton(path: node.path)
                }

                if eligibility.canTrash {
                    Button(action: onRequestTrash) {
                        Image(systemName: "trash")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppTheme.danger)
                            .frame(width: 28, height: 28)
                            .background(AppTheme.danger.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("安全移入废纸篓（支持在审计日志一键放回原处）")
                } else {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textTertiary.opacity(0.75))
                        .frame(width: 28, height: 28)
                        .help(eligibility.explanation)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(isFocused ? AppTheme.selectedCardSurface : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if node.isNavigableDirectory {
                onDrillDown()
            } else {
                onSelectFocus()
            }
        }
        .contextMenu {
            if node.kind != .aggregatedOthers {
                if node.isNavigableDirectory {
                    Button(action: onDrillDown) {
                        Label("下钻进入目录", systemImage: "arrow.down.right.circle")
                    }
                }
                if node.kind == .file || node.kind == .package {
                    Button {
                        QuickLookPreviewController.shared.preview(path: node.path)
                    } label: {
                        Label("快速预览 (QuickLook)", systemImage: "eye")
                    }
                }
                Button {
                    PermissionManager.revealInFinder(path: node.path)
                } label: {
                    Label("在访达中显示", systemImage: "folder")
                }
                Button {
                    QuickLookPreviewController.copyPathToPasteboard(node.path)
                } label: {
                    Label("复制完整路径", systemImage: "doc.on.doc")
                }
                if eligibility.canTrash {
                    Divider()
                    Button(role: .destructive, action: onRequestTrash) {
                        Label("安全移入废纸篓", systemImage: "trash")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var nodeIconView: some View {
        switch node.kind {
        case .directory:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(barColor.opacity(0.13))
                Image(systemName: "folder.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(barColor)
            }
        case .package:
            Image(nsImage: FileIconCache.shared.icon(forPath: node.path, isPackage: true))
                .resizable()
                .aspectRatio(contentMode: .fit)
        case .file:
            Image(nsImage: FileIconCache.shared.icon(forPath: node.path, isPackage: false))
                .resizable()
                .aspectRatio(contentMode: .fit)
        case .aggregatedOthers:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AppTheme.subtleFill)
                Image(systemName: "ellipsis.circle.fill")
                    .font(.system(size: 13.5))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func kindBadge(eligibility: SpaceLensTrashEligibility) -> some View {
        switch eligibility {
        case .safeRecommended:
            StatusTagPill(text: "纯缓存·推荐可清", tone: .emerald)
        case .cautionAllowed:
            if node.kind == .package && node.url.pathExtension.lowercased() == "app" {
                StatusTagPill(text: "应用包", tone: .ocean)
            } else if node.kind == .file {
                StatusTagPill(text: "独立文件", tone: .slate)
            } else {
                StatusTagPill(text: "可移至废纸篓", tone: .amber)
            }
        case .locked:
            if node.isNavigableDirectory {
                StatusTagPill(text: "\(node.directItemCount) 项", tone: .slate)
            } else if node.kind == .aggregatedOthers {
                StatusTagPill(text: "零碎汇总", tone: .slate)
            }
        }
    }
}
