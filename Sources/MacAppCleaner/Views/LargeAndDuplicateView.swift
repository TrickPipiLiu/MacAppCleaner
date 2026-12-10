import SwiftUI
import AppKit

struct LargeAndDuplicateView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var store: LargeDuplicateStore

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.store = viewModel.largeDuplicateStore
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "doc.on.doc.fill",
                iconTone: .ocean,
                title: "大文件雷达与重复文件去重",
                subtitle: "定位闲置大文件，SHA-256 精准去重并必留原件"
            ) {
                SegmentedTabStrip(
                    items: LargeDuplicateSubTab.allCases,
                    selection: $store.largeDupSubTab,
                    titleProvider: \.rawValue
                )
            }

            // 顶部扫描目录配置条
            HStack(spacing: 10) {
                Label("扫描目录", systemImage: "folder.badge.magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.largeDupScanRoots, id: \.path) { rootURL in
                            HStack(spacing: 5) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(AppTheme.brand)
                                Text(abbreviateHome(rootURL.path))
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Button {
                                    store.removeLargeDupScanFolder(rootURL)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(AppTheme.textTertiary)
                                }
                                .buttonStyle(.plain)
                                .help("移除该扫描目录")
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(AppTheme.cardSurface)
                            .clipShape(Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
                            }
                        }
                    }
                }

                Button {
                    store.addLargeDupScanFolderViaPanel()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.brand)
                        Text("添加目录...")
                    }
                }
                .buttonStyle(SubtleSecondaryButtonStyle())

                Spacer()

                Menu {
                    ForEach(LargeFileThreshold.allCases) { opt in
                        Button {
                            store.largeFileThreshold = opt
                            Task { await store.runLargeAndDuplicatesScan() }
                        } label: {
                            if store.largeFileThreshold == opt {
                                Label("大文件阈值：\(opt.label)", systemImage: "checkmark")
                            } else {
                                Text("大文件阈值：\(opt.label)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppTheme.brand)
                        Text("大文件 \(store.largeFileThreshold.label)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .fixedSize(horizontal: true, vertical: false)

                Button {
                    Task { await store.runLargeAndDuplicatesScan() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(store.hasScannedLargeDupOnce ? "重新扫描" : "开始扫描")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(store.isScanningLargeDup || store.largeDupScanRoots.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if store.isScanningLargeDup {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在极速遍历常规文件并计算三级流式 SHA-256 精确指纹（自动跳过 .app/.photoslibrary/.git）...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                    Button("停止扫描") {
                        store.cancelLargeAndDuplicatesScan()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.largeDupScanRoots.isEmpty {
                ContentUnavailableView {
                    Label("请先添加要巡检的文件夹", systemImage: "folder.badge.plus")
                } description: {
                    Text("推荐添加 ~/Downloads、~/Movies 或外接归档目录；系统资源库与密钥目录会被自动拦截。")
                } actions: {
                    Button("选择要扫描的文件夹") {
                        store.addLargeDupScanFolderViaPanel()
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                }
            } else {
                switch store.largeDupSubTab {
                case .largeFiles:
                    LargeFilesSubView(viewModel: viewModel, store: store)
                case .duplicateFiles:
                    DuplicateFilesSubView(viewModel: viewModel, store: store)
                }
            }
        }
        .background(AppTheme.canvasBackground)
        .task {
            // 仅在已具备完全磁盘访问权限时自动起扫，避免未授权时切入大文件/去重页触发系统连续目录权限弹窗
            if viewModel.hasFullDiskAccess && !store.hasScannedLargeDupOnce && !store.largeDupScanRoots.isEmpty {
                await store.runLargeAndDuplicatesScan()
            }
        }
    }

    private func abbreviateHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}

// MARK: - 子页签 1：大体积文件雷达

private struct LargeFilesSubView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var store: LargeDuplicateStore

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private var selectedItems: [LargeFileItem] {
        store.largeFileItems.filter(\.isSelected)
    }

    private var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var allLargeBytes: Int64 {
        store.largeFileItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var maxSingleFileBytes: Int64 {
        store.filteredLargeFileItems.map(\.sizeBytes).max() ?? 1
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        LargeCatPill(
                            title: "全部类型",
                            icon: "square.stack.3d.up.fill",
                            bytes: allLargeBytes,
                            isActive: store.largeFileCategoryFilter == nil
                        ) {
                            store.largeFileCategoryFilter = nil
                        }

                        ForEach(LargeFileCategory.allCases) { cat in
                            LargeCatPill(
                                title: cat.rawValue,
                                icon: cat.icon,
                                bytes: store.totalLargeFileBytes(for: cat),
                                isActive: store.largeFileCategoryFilter == cat
                            ) {
                                store.largeFileCategoryFilter = (store.largeFileCategoryFilter == cat) ? nil : cat
                            }
                        }
                    }
                }

                Spacer()

                ModernSearchField(
                    placeholder: "搜索大文件名称...",
                    text: $store.largeDupSearchQuery,
                    width: 175
                )

                Button("取消全选") {
                    store.deselectAllLargeFiles()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(selectedItems.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(AppTheme.canvasBackground)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if store.filteredLargeFileItems.isEmpty {
                ContentUnavailableView {
                    Label(
                        store.hasScannedLargeDupOnce
                            ? "未发现达到 \(store.largeFileThreshold.label) 的大文件"
                            : "准备扫描大体积文件",
                        systemImage: "doc.zipper"
                    )
                } description: {
                    Text("可在右上角调低体积阈值（如 ≥ 50 MB）或点击「添加目录...」扩展扫描范围。")
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.filteredLargeFileItems.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 12) {
                                CheckToggleBox(isChecked: item.isSelected) {
                                    store.toggleLargeFileSelection(id: item.id)
                                }

                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(AppTheme.subtleFill)
                                        .frame(width: 34, height: 34)
                                    Image(systemName: item.category.icon)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(AppTheme.brand)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(item.fileName)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)

                                        StatusTagPill(text: item.category.rawValue, tone: .slate)

                                        if item.isHighRiskDataFile {
                                            StatusTagPill(text: "虚拟机/数据库 · 谨慎核对", icon: "exclamationmark.triangle.fill", tone: .crimson)
                                        } else if item.idleDays >= 30 {
                                            StatusTagPill(text: "闲置 \(item.idleDays) 天", icon: "clock.fill", tone: .amber)
                                        }
                                    }

                                    ProportionalVolumeBar(
                                        value: item.sizeBytes,
                                        maxTotal: maxSingleFileBytes,
                                        tint: item.idleDays >= 30 ? AppTheme.ochre : AppTheme.brand
                                    )
                                    .frame(maxWidth: 300)

                                    let dateStr = item.lastModified.map { Self.shortDateFormatter.string(from: $0) } ?? "未知日期"
                                    Text("\(item.path)  ·  修改于 \(dateStr)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(AppTheme.textTertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 12)

                                Text(ByteFormatter.string(from: item.sizeBytes))
                                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textPrimary)

                                QuickLookPreviewButton(path: item.path, tooltip: "快速预览该大文件")

                                FinderRevealButton(path: item.path, tooltip: "在访达中定位该文件")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button {
                                    QuickLookPreviewController.shared.preview(path: item.path)
                                } label: {
                                    Label("快速预览 (QuickLook)", systemImage: "eye")
                                }
                                Button {
                                    PermissionManager.revealInFinder(path: item.path)
                                } label: {
                                    Label("在访达中显示", systemImage: "folder")
                                }
                                Button {
                                    QuickLookPreviewController.copyPathToPasteboard(item.path)
                                } label: {
                                    Label("复制完整路径", systemImage: "doc.on.doc")
                                }
                                Divider()
                                Button {
                                    store.toggleLargeFileSelection(id: item.id)
                                } label: {
                                    Label(item.isSelected ? "取消勾选" : "勾选待清理", systemImage: item.isSelected ? "minus.circle" : "checkmark.circle")
                                }
                            }

                            if idx < store.filteredLargeFileItems.count - 1 {
                                Rectangle()
                                    .fill(AppTheme.dividerLine)
                                    .frame(height: 1)
                                    .padding(.leading, 52)
                            }
                        }
                    }
                    .elevatedCard(padding: 0, cornerRadius: 12)
                    .padding(24)
                }
            }

            StickyActionFooter(
                safetyHint: "大文件默认全部不勾选；所有勾选项仅移入系统废纸篓并留存原路径以便随时还原",
                selectedCount: selectedItems.count,
                selectedBytes: selectedBytes,
                buttonTitle: viewModel.isExecutingCleanup ? "正在安全移入废纸篓..." : "将已选大文件移入废纸篓",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                store.showLargeFilesConfirm = true
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedItems.count) 个大文件移入废纸篓？",
            isPresented: $store.showLargeFilesConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（释放 \(ByteFormatter.string(from: selectedBytes))）", role: .destructive) {
                Task { await store.executeSelectedLargeFilesCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("文件将进入系统废纸篓并记录完整原路径，如有需要可随时从废纸篓放回原处。")
        }
    }
}

// MARK: - 子页签 2：SHA-256 重复文件精准去重

private struct DuplicateFilesSubView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var store: LargeDuplicateStore

    private var selectedMembersCount: Int {
        store.duplicateGroups.flatMap(\.members).filter(\.isSelected).count
    }

    private var selectedReclaimBytes: Int64 {
        store.duplicateGroups.reduce(0) { $0 + $1.selectedBytes }
    }

    private var totalReclaimableBytes: Int64 {
        store.duplicateGroups.reduce(0) { $0 + $1.reclaimableBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.sage)
                        .fixedSize()
                    Text("全文件 SHA-256 校验 · 每组强制保留 1 份原件，禁止全部删空")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(0)

                HStack(spacing: 8) {
                    ModernSearchField(
                        placeholder: "搜索重复文件名...",
                        text: $store.largeDupSearchQuery,
                        width: 170
                    )

                    Button("智能勾选副本") {
                        store.autoSelectDuplicateExtrasKeepingOriginal()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(store.duplicateGroups.isEmpty)

                    Button("取消全选") {
                        store.deselectAllDuplicates()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(selectedMembersCount == 0)
                }
                .layoutPriority(2)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(AppTheme.canvasBackground)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if store.filteredDuplicateGroups.isEmpty {
                ContentUnavailableView(
                    store.hasScannedLargeDupOnce ? "未发现 ≥ 1 MB 的完全重复文件" : "准备检测精确重复文件",
                    systemImage: "doc.on.doc",
                    description: Text("仅当两个文件大小完全一致且全文件流式 SHA-256 摘要 100% 相同时才会归为重复组")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        HStack(spacing: 14) {
                            MetricSummaryCard(
                                title: "检出精确重复文件组",
                                value: "\(store.duplicateGroups.count) 组",
                                subtitle: "100% 全量 SHA-256 字节级一致",
                                icon: "doc.on.doc.fill",
                                tone: .ocean
                            )
                            MetricSummaryCard(
                                title: "保留原件后可释放上限",
                                value: ByteFormatter.string(from: totalReclaimableBytes),
                                subtitle: "每组自动守护 1 份原始文件",
                                icon: "checkmark.shield.fill",
                                tone: .emerald
                            )
                            MetricSummaryCard(
                                title: "当前已勾选冗余副本",
                                value: ByteFormatter.string(from: selectedReclaimBytes),
                                subtitle: "已选 \(selectedMembersCount) 个多余副本",
                                icon: "sparkles",
                                tone: .accent
                            )
                        }

                        ForEach(store.filteredDuplicateGroups) { group in
                            let unselectedCount = group.members.filter { !$0.isSelected }.count
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(spacing: 10) {
                                    Image(systemName: "doc.on.doc.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(AppTheme.brand)

                                    Text(group.displayTitle)
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)

                                    StatusTagPill(text: "共 \(group.members.count) 份 · 单份 \(ByteFormatter.string(from: group.eachSizeBytes))", tone: .slate)
                                    StatusTagPill(text: "SHA-256 \(String(group.sha256Hex.prefix(10)))…", tone: .ocean)

                                    Spacer()

                                    Text("可省 \(ByteFormatter.string(from: group.reclaimableBytes))")
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.sage)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(AppTheme.subtleFill.opacity(0.45))

                                Rectangle()
                                    .fill(AppTheme.dividerLine)
                                    .frame(height: 1)

                                ForEach(Array(group.members.enumerated()), id: \.element.id) { idx, member in
                                    let isLastRemainingKeep = (!member.isSelected && unselectedCount <= 1)
                                    HStack(spacing: 12) {
                                        CheckToggleBox(
                                            isChecked: member.isSelected,
                                            isLocked: isLastRemainingKeep
                                        ) {
                                            store.toggleDuplicateMemberSelection(groupID: group.id, memberID: member.id)
                                        }

                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 8) {
                                                Text(member.fileName)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(AppTheme.textPrimary)

                                                if isLastRemainingKeep {
                                                    StatusTagPill(text: "锁定保留原件（防全删）", icon: "lock.fill", tone: .emerald)
                                                } else if member.isRecommendedKeep && !member.isSelected {
                                                    StatusTagPill(text: "推荐保留", tone: .emerald)
                                                } else if member.isSelected {
                                                    StatusTagPill(text: "待清理冗余副本", tone: .amber)
                                                }
                                            }

                                            Text(member.path)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(AppTheme.textTertiary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }

                                        Spacer()

                                        QuickLookPreviewButton(path: member.path, tooltip: "快速预览该副本")

                                        FinderRevealButton(path: member.path, tooltip: "在访达中定位该副本")
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                    .contextMenu {
                                        Button {
                                            QuickLookPreviewController.shared.preview(path: member.path)
                                        } label: {
                                            Label("快速预览 (QuickLook)", systemImage: "eye")
                                        }
                                        Button {
                                            PermissionManager.revealInFinder(path: member.path)
                                        } label: {
                                            Label("在访达中显示", systemImage: "folder")
                                        }
                                        Button {
                                            QuickLookPreviewController.copyPathToPasteboard(member.path)
                                        } label: {
                                            Label("复制完整路径", systemImage: "doc.on.doc")
                                        }
                                        if !isLastRemainingKeep {
                                            Divider()
                                            Button {
                                                store.toggleDuplicateMemberSelection(groupID: group.id, memberID: member.id)
                                            } label: {
                                                Label(member.isSelected ? "取消勾选" : "勾选待清理", systemImage: member.isSelected ? "minus.circle" : "checkmark.circle")
                                            }
                                        }
                                    }

                                    if idx < group.members.count - 1 {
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
                    .padding(24)
                }
            }

            StickyActionFooter(
                safetyHint: "每组至少强制保留 1 份未勾选原件；勾选中多余副本安全移入废纸篓并记录原路径",
                selectedCount: selectedMembersCount,
                selectedBytes: selectedReclaimBytes,
                buttonTitle: viewModel.isExecutingCleanup ? "正在安全移入废纸篓..." : "清理已选重复副本",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                store.showDuplicatesConfirm = true
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedMembersCount) 个重复文件副本移入废纸篓？",
            isPresented: $store.showDuplicatesConfirm,
            titleVisibility: .visible
        ) {
            Button("移入废纸篓（释放 \(ByteFormatter.string(from: selectedReclaimBytes))）", role: .destructive) {
                Task { await store.executeSelectedDuplicatesCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("每组已强制至少保留 1 份原件，被移除的多余副本进入系统废纸篓，随时可以找回。")
        }
    }
}

private struct LargeCatPill: View {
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
