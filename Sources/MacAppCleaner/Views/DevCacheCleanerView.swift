import SwiftUI
import AppKit

struct DevCacheCleanerView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeroHeader(
                icon: "wrench.and.screwdriver.fill",
                iconTone: .accent,
                title: "开发者缓存与 AI 工程瘦身",
                subtitle: "释放 IDE 缓存、闲置工程构建产物、模拟器/Docker、AI 编辑器旧版插件与本地大模型"
            ) {
                SegmentedTabStrip(
                    items: DevModuleSubTab.allCases,
                    selection: $viewModel.devSubTab,
                    titleProvider: \.rawValue
                )
            }

            switch viewModel.devSubTab {
            case .globalCaches:
                GlobalDevCachesSubView(viewModel: viewModel)
            case .projectArtifacts:
                StaleProjectArtifactsSubView(viewModel: viewModel)
            case .simulatorsAndDocker:
                SimulatorsAndDockerSubView(viewModel: viewModel)
            case .aiEditorsAndModels:
                AIEditorsAndModelsSubView(viewModel: viewModel)
            }
        }
        .background(AppTheme.canvasBackground)
    }
}

// MARK: - 子工作台 A：全局工具与包管理器缓存

private struct GlobalDevCachesSubView: View {
    @ObservedObject var viewModel: AppViewModel

    private var selectedItems: [DevCacheItem] {
        viewModel.devCacheItems.filter(\.isSelected)
    }

    private var selectedTotalBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var allDetectedBytes: Int64 {
        viewModel.devCacheItems.reduce(0) { $0 + $1.sizeBytes }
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
                            isActive: viewModel.devCacheEcosystemFilter == nil
                        ) {
                            viewModel.devCacheEcosystemFilter = nil
                        }

                        ForEach(DevCacheEcosystem.allCases) { eco in
                            FilterStatPill(
                                title: eco.rawValue,
                                icon: eco.icon,
                                bytes: viewModel.totalBytes(for: eco),
                                isActive: viewModel.devCacheEcosystemFilter == eco
                            ) {
                                viewModel.devCacheEcosystemFilter = (viewModel.devCacheEcosystemFilter == eco) ? nil : eco
                            }
                        }
                    }
                }

                Spacer(minLength: 8)

                Button("推荐勾选") {
                    viewModel.selectSafeDevCachesOnly()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(viewModel.devCacheItems.isEmpty)

                Button("取消全选") {
                    viewModel.deselectAllDevCaches()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(viewModel.devCacheItems.isEmpty)

                Button {
                    Task { await viewModel.runDevCachesScan() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("刷新")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(viewModel.isScanningDevCaches)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if !viewModel.protectedJetBrainsNotes.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppTheme.sage)
                    Text("已自动锁定保护本机最新活跃 IDE 插件与设置目录：\(viewModel.protectedJetBrainsNotes.joined(separator: "  ·  "))")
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

            if viewModel.isScanningDevCaches {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在深度检索 JetBrains 多版本目录、SwiftPM、CocoaPods、Homebrew 与 npm 缓存体积...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredDevCacheItems.isEmpty {
                ContentUnavailableView {
                    Label(
                        viewModel.hasScannedDevCachesOnce ? "当前生态下非常干净，无缓存堆积" : "准备扫描开发者全局缓存",
                        systemImage: "wrench.and.screwdriver"
                    )
                } description: {
                    Text("自动锁定保护 ~/.npmrc、~/Library/org.swift.swiftpm 与当前最新版 Rider 配置目录。")
                } actions: {
                    if !viewModel.hasScannedDevCachesOnce {
                        Button("立即扫描全局缓存") {
                            Task { await viewModel.runDevCachesScan() }
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                    } else if viewModel.devCacheEcosystemFilter != nil {
                        Button("查看全部生态") {
                            viewModel.devCacheEcosystemFilter = nil
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(DevCacheEcosystem.allCases) { eco in
                            let groupItems = viewModel.filteredDevCacheItems.filter { $0.ecosystem == eco }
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
                                                viewModel.toggleDevCacheSelection(id: item.id)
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
                buttonTitle: viewModel.isExecutingCleanup ? "正在移入废纸篓..." : "移入废纸篓释放空间",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                viewModel.showDevCachesConfirm = true
            }
        }
        .task {
            if !viewModel.hasScannedDevCachesOnce {
                await viewModel.runDevCachesScan()
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedItems.count) 项开发者缓存移入废纸篓？",
            isPresented: $viewModel.showDevCachesConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（预计释放 \(ByteFormatter.string(from: selectedTotalBytes))）", role: .destructive) {
                Task { await viewModel.executeSelectedDevCachesCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有缓存目录均移入系统废纸篓并记录审计路径，不会删除任何源代码、环境变量或私有源登录凭证。")
        }
    }
}

// MARK: - 子工作台 B：闲置项目构建产物扫描

private struct StaleProjectArtifactsSubView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private var allItems: [ProjectArtifactItem] {
        viewModel.projectArtifactGroups.flatMap(\.items)
    }

    private var selectedItems: [ProjectArtifactItem] {
        allItems.filter(\.isSelected)
    }

    private var selectedTotalBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var allDetectedBytes: Int64 {
        allItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var maxGroupBytes: Int64 {
        viewModel.filteredProjectArtifactGroups.map(\.totalSizeBytes).max() ?? 1
    }

    var body: some View {
        VStack(spacing: 0) {
            // 工作区与阈值配置区
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label("监控工作区", systemImage: "folder.badge.gearshape")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(viewModel.projectScanRoots, id: \.path) { rootURL in
                                HStack(spacing: 5) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(AppTheme.brand)
                                    Text(abbreviateHome(rootURL.path))
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Button {
                                        viewModel.removeWorkspaceFolder(rootURL)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("移除该监控目录")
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
                        viewModel.addWorkspaceFolderViaPanel()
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
                        ForEach(StaleDaysThreshold.allCases) { opt in
                            Button {
                                viewModel.staleDaysThreshold = opt
                                Task { await viewModel.runProjectArtifactsScan() }
                            } label: {
                                if viewModel.staleDaysThreshold == opt {
                                    Label(opt.label, systemImage: "checkmark")
                                } else {
                                    Text(opt.label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.brand)
                            Text(viewModel.staleDaysThreshold.label)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())

                    Button {
                        Task { await viewModel.runProjectArtifactsScan() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("扫描")
                        }
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .disabled(viewModel.isScanningProjectArtifacts || viewModel.projectScanRoots.isEmpty)
                }

                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            FilterStatPill(
                                title: "全部产物",
                                icon: "folder.fill.badge.gearshape",
                                bytes: allDetectedBytes,
                                isActive: viewModel.projectArtifactKindFilter == nil
                            ) {
                                viewModel.projectArtifactKindFilter = nil
                            }

                            ForEach(ProjectArtifactKind.allCases) { kind in
                                let kindBytes = viewModel.totalProjectArtifactBytes(for: kind)
                                if kindBytes > 0 || viewModel.projectArtifactKindFilter == kind {
                                    FilterStatPill(
                                        title: kind.shortBadge,
                                        icon: kind.symbolName,
                                        bytes: kindBytes,
                                        isActive: viewModel.projectArtifactKindFilter == kind
                                    ) {
                                        viewModel.projectArtifactKindFilter = (viewModel.projectArtifactKindFilter == kind) ? nil : kind
                                    }
                                }
                            }
                        }
                    }

                    Spacer()

                    ModernSearchField(
                        placeholder: "搜索项目名称...",
                        text: $viewModel.projectSearchQuery,
                        width: 170
                    )

                    Button("仅选闲置项目") {
                        viewModel.selectIdleProjectsOnly()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(viewModel.projectArtifactGroups.isEmpty)

                    Button("取消全选") {
                        viewModel.deselectAllProjectArtifacts()
                    }
                    .buttonStyle(SubtleSecondaryButtonStyle())
                    .disabled(viewModel.projectArtifactGroups.isEmpty)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if viewModel.isScanningProjectArtifacts {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在极速分析项目源码最后活跃时间与构建产物目录...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.projectScanRoots.isEmpty {
                ContentUnavailableView {
                    Label("请先添加代码工作区目录", systemImage: "folder.badge.plus")
                } description: {
                    Text("点击上方「添加目录...」选择 ~/RiderProjects、~/Projects 等开发文件夹。")
                } actions: {
                    Button("选择代码工作区文件夹") {
                        viewModel.addWorkspaceFolderViaPanel()
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                }
            } else if viewModel.filteredProjectArtifactGroups.isEmpty {
                ContentUnavailableView {
                    Label(
                        viewModel.hasScannedProjectArtifactsOnce
                            ? "未发现符合当前闲置天数的构建产物"
                            : "准备扫描闲置项目的构建与依赖产物",
                        systemImage: "shippingbox.and.arrow.backward"
                    )
                } description: {
                    Text(
                        viewModel.hasScannedProjectArtifactsOnce
                            ? "可将右上角阈值切换为「显示全部项目（含近期活跃）」查看所有工程占用，或添加其他代码目录。"
                            : "严格校验同级是否存在 .csproj、package.json、Package.swift 或 Cargo.toml，绝不误伤手写 bin 脚本目录。"
                    )
                } actions: {
                    if !viewModel.hasScannedProjectArtifactsOnce {
                        Button("立即开始扫描") {
                            Task { await viewModel.runProjectArtifactsScan() }
                        }
                        .buttonStyle(BrandPrimaryButtonStyle())
                    } else if viewModel.staleDaysThreshold != .includeAll {
                        Button("切换为「显示全部项目（含近期活跃）」") {
                            viewModel.staleDaysThreshold = .includeAll
                            Task { await viewModel.runProjectArtifactsScan() }
                        }
                        .buttonStyle(SubtleSecondaryButtonStyle())
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(viewModel.filteredProjectArtifactGroups) { group in
                            DisclosureGroup {
                                VStack(spacing: 0) {
                                    Rectangle()
                                        .fill(AppTheme.dividerLine)
                                        .frame(height: 1)
                                        .padding(.vertical, 8)

                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                        HStack(spacing: 12) {
                                            CheckToggleBox(isChecked: item.isSelected) {
                                                viewModel.toggleProjectArtifactItem(groupID: group.id, itemID: item.id)
                                            }

                                            Image(systemName: item.kind.symbolName)
                                                .font(.system(size: 13.5))
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .frame(width: 22)

                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(item.relativePath)
                                                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    StatusTagPill(text: item.kind.shortBadge, tone: .slate)
                                                }
                                                Text(item.markerProof)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(AppTheme.textSecondary)
                                            }

                                            Spacer()

                                            Text(ByteFormatter.string(from: item.sizeBytes))
                                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textPrimary)

                                            FinderRevealButton(path: item.path, tooltip: "在访达中查看该构建目录")
                                        }
                                        .padding(.vertical, 6)

                                        if idx < group.items.count - 1 {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                                .padding(.leading, 42)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    let allGroupSelected = group.items.allSatisfy(\.isSelected)
                                    CheckToggleBox(isChecked: allGroupSelected) {
                                        viewModel.setProjectGroupSelection(groupID: group.id, selected: !allGroupSelected)
                                    }

                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 8) {
                                            Text(group.projectName)
                                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                                .foregroundStyle(AppTheme.textPrimary)

                                            StatusTagPill(
                                                text: group.idleDays == 0 ? "今日活跃" : (group.idleDays >= 30 ? "已闲置 \(group.idleDays) 天" : "\(group.idleDays) 天前活跃"),
                                                icon: group.idleDays >= 30 ? "clock.fill" : "bolt.fill",
                                                tone: group.idleDays >= 30 ? .emerald : .ocean
                                            )

                                            if group.isSelfCleanerRepo {
                                                StatusTagPill(text: "本工具源码工程", tone: .accent)
                                            }

                                            StatusTagPill(text: group.uniqueKindsSummary, tone: .slate)
                                        }

                                        ProportionalVolumeBar(
                                            value: group.totalSizeBytes,
                                            maxTotal: maxGroupBytes,
                                            tint: group.idleDays >= 30 ? AppTheme.sage : AppTheme.brand
                                        )
                                        .frame(maxWidth: 320)

                                        Text("\(abbreviateHome(group.projectRootURL.path))  ·  最近源码变更 \(Self.shortDateFormatter.string(from: group.lastSourceModifiedDate))  ·  含 \(group.items.count) 个产物目录")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(AppTheme.textTertiary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }

                                    Spacer()

                                    Text(ByteFormatter.string(from: group.totalSizeBytes))
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textPrimary)

                                    FinderRevealButton(path: group.projectRootURL.path, tooltip: "在访达打开项目根目录")
                                }
                                .padding(.vertical, 4)
                            }
                            .elevatedCard(padding: 14, cornerRadius: 12)
                        }
                    }
                    .padding(24)
                }
            }

            StickyActionFooter(
                safetyHint: "零源码损耗：仅移走编译输出与依赖缓存，项目源码、.git 仓库及配置文件 100% 完好",
                selectedCount: selectedItems.count,
                selectedBytes: selectedTotalBytes,
                buttonTitle: viewModel.isExecutingCleanup ? "正在移入废纸篓..." : "清理已选项目构建产物",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                viewModel.showProjectArtifactsConfirm = true
            }
        }
        .task {
            if !viewModel.hasScannedProjectArtifactsOnce {
                await viewModel.runProjectArtifactsScan()
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedItems.count) 个项目构建产物目录移入废纸篓？",
            isPresented: $viewModel.showProjectArtifactsConfirm,
            titleVisibility: .visible
        ) {
            Button("移入废纸篓（预计释放 \(ByteFormatter.string(from: selectedTotalBytes))）", role: .destructive) {
                Task { await viewModel.executeSelectedProjectArtifactsCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("日后重新开发该项目时执行 npm install / dotnet build / swift build 即可自动重建。")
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

// MARK: - 子工作台 C：iOS Simulator 闲置模拟器与 Docker 空间引导

private struct SimulatorsAndDockerSubView: View {
    @ObservedObject var viewModel: AppViewModel

    private var selectedSimulatorBytes: Int64 {
        guard let snap = viewModel.simDockerSnapshot else { return 0 }
        let devBytes = snap.simulators.filter { $0.isSelected && !$0.isBooted }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let cacheBytes = snap.selectSimulatorCaches ? snap.simulatorCachesBytes : 0
        return devBytes + cacheBytes
    }

    private var selectedSimulatorCount: Int {
        guard let snap = viewModel.simDockerSnapshot else { return 0 }
        let devCount = snap.simulators.filter { $0.isSelected && !$0.isBooted }.count
        return devCount + (snap.selectSimulatorCaches && snap.simulatorCachesURL != nil ? 1 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("自动检测 CoreSimulator 虚拟机实例及 Docker / OrbStack / Colima 容器虚拟磁盘占用", systemImage: "iphone.and.arrow.forward")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)

                Spacer()

                Button {
                    Task { await viewModel.runSimulatorsAndDockerScan() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("重新巡检")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(viewModel.isScanningSimDocker)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if viewModel.isScanningSimDocker {
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在读取 CoreSimulator 设备快照与 Docker 虚拟磁盘物理块占用...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let snap = viewModel.simDockerSnapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        // 卡片区块 1：iOS Simulator
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Apple 平台模拟器实例与共享缓存 (CoreSimulator)", systemImage: "iphone.gen3")
                                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(AppTheme.textPrimary)

                                Spacer()

                                if snap.hasSimctlCLI {
                                    Button("一键清理淘汰旧系统设备 (simctl delete unavailable)") {
                                        Task { await viewModel.deleteUnavailableSimulatorsViaSimctl() }
                                    }
                                    .buttonStyle(SubtleSecondaryButtonStyle())
                                    .disabled(viewModel.isExecutingCleanup)
                                }
                            }

                            if snap.simulatorCachesURL == nil && snap.simulators.isEmpty {
                                HStack(spacing: 12) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppTheme.sage)
                                    Text("当前本机未发现占用空间的 iOS Simulator 设备数据或 dyld 缓存。")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .elevatedCard(padding: 16, cornerRadius: 12)
                            } else {
                                VStack(spacing: 0) {
                                    if let cacheURL = snap.simulatorCachesURL {
                                        HStack(spacing: 12) {
                                            CheckToggleBox(
                                                isChecked: snap.selectSimulatorCaches,
                                                isLocked: snap.simulators.contains(where: \.isBooted)
                                            ) {
                                                viewModel.toggleSimulatorDyldCacheSelection()
                                            }

                                            VStack(alignment: .leading, spacing: 3) {
                                                HStack(spacing: 8) {
                                                    Text("CoreSimulator dyld 共享符号缓存")
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    StatusTagPill(text: "安全纯缓存", tone: .emerald)
                                                }
                                                Text("\(cacheURL.path) · 清理不丢模拟器数据，下次启动模拟器时自动生成")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textTertiary)
                                                    .lineLimit(1)
                                            }

                                            Spacer()

                                            Text(ByteFormatter.string(from: snap.simulatorCachesBytes))
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textPrimary)
                                        }
                                        .padding(14)

                                        if !snap.simulators.isEmpty {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                                .padding(.leading, 48)
                                        }
                                    }

                                    ForEach(Array(snap.simulators.enumerated()), id: \.element.id) { index, sim in
                                        HStack(spacing: 12) {
                                            CheckToggleBox(isChecked: sim.isSelected, isLocked: sim.isBooted) {
                                                viewModel.toggleSimulatorSelection(udid: sim.udid)
                                            }

                                            VStack(alignment: .leading, spacing: 3) {
                                                HStack(spacing: 8) {
                                                    Text(sim.name)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    StatusTagPill(text: sim.runtimeDisplayName, tone: .slate)
                                                    StatusTagPill(text: sim.statusLabel, tone: simTone(sim))
                                                }
                                                Text("UDID: \(sim.udid)")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(AppTheme.textTertiary)
                                            }

                                            Spacer()

                                            if snap.hasSimctlCLI && !sim.isBooted && sim.isAvailable {
                                                Button("重置净空") {
                                                    viewModel.requestEraseSingleSimulator(sim)
                                                }
                                                .buttonStyle(SubtleSecondaryButtonStyle())
                                                .help("保留模拟器壳子，仅清空内部安装的测试 App 与缓存（将弹出二次确认）")
                                            }

                                            Text(ByteFormatter.string(from: sim.sizeBytes))
                                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(AppTheme.textPrimary)

                                            FinderRevealButton(path: sim.directoryURL.path)
                                        }
                                        .padding(14)

                                        if index < snap.simulators.count - 1 {
                                            Rectangle()
                                                .fill(AppTheme.dividerLine)
                                                .frame(height: 1)
                                                .padding(.leading, 48)
                                        }
                                    }
                                }
                                .elevatedCard(padding: 0, cornerRadius: 12)

                                HStack {
                                    Spacer()
                                    Button {
                                        viewModel.showSimulatorTrashConfirm = true
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "trash.fill")
                                                .font(.system(size: 12, weight: .semibold))
                                            Text("将已选模拟器与缓存移入废纸篓 (\(selectedSimulatorCount) 项 · \(ByteFormatter.string(from: selectedSimulatorBytes)))")
                                        }
                                    }
                                    .buttonStyle(BrandPrimaryButtonStyle(isDestructive: true))
                                    .disabled(selectedSimulatorCount == 0 || viewModel.isExecutingCleanup)
                                }
                            }
                        }

                        // 卡片区块 2：Docker / OrbStack / Colima
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Docker / 容器引擎虚拟磁盘检测与无损瘦身引导", systemImage: "shippingbox.and.arrow.backward.fill")
                                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(AppTheme.textPrimary)

                                Spacer()

                                StatusTagPill(
                                    text: snap.isDockerDaemonRunning ? "Docker 引擎在线" : "Docker 守护进程未运行",
                                    icon: snap.isDockerDaemonRunning ? "checkmark.circle.fill" : "moon.zzz.fill",
                                    tone: snap.isDockerDaemonRunning ? .emerald : .amber
                                )
                            }

                            HStack(spacing: 10) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppTheme.sage)
                                Text("防毁库保护：直接删除 Docker.raw 会导致所有本地容器与 MySQL / Redis / Postgres 数据卷永久丢失。SafetyGuard 已硬编码锁死底层虚拟磁盘文件，请使用下方无损指令安全释放悬空空间。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppTheme.sage.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(AppTheme.sage.opacity(0.18), lineWidth: 1)
                            }

                            if snap.dockerDisks.isEmpty && snap.dockerBinaryPath == nil {
                                HStack(spacing: 12) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppTheme.textTertiary)
                                    Text("当前本机未检测到 Docker Desktop、OrbStack 或 Colima 虚拟磁盘镜像。")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Spacer()
                                }
                                .elevatedCard(padding: 16, cornerRadius: 12)
                            } else {
                                if !snap.dockerDisks.isEmpty {
                                    VStack(spacing: 0) {
                                        ForEach(Array(snap.dockerDisks.enumerated()), id: \.element.id) { idx, disk in
                                            HStack(spacing: 12) {
                                                VStack(alignment: .leading, spacing: 4) {
                                                    HStack(spacing: 8) {
                                                        Text("\(disk.engineName) 虚拟磁盘镜像")
                                                            .font(.system(size: 13, weight: .semibold))
                                                            .foregroundStyle(AppTheme.textPrimary)
                                                        StatusTagPill(text: "硬锁定保护", icon: "lock.fill", tone: .emerald)
                                                    }
                                                    Text(disk.diskURL.path)
                                                        .font(.system(size: 11, design: .monospaced))
                                                        .foregroundStyle(AppTheme.textTertiary)
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                }

                                                Spacer()

                                                VStack(alignment: .trailing, spacing: 2) {
                                                    Text("实际物理占用：\(ByteFormatter.string(from: disk.allocatedPhysicalBytes))")
                                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                                        .monospacedDigit()
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    Text("稀疏逻辑上限：\(ByteFormatter.string(from: disk.logicalCapBytes))")
                                                        .font(.system(size: 11, design: .monospaced))
                                                        .foregroundStyle(AppTheme.textTertiary)
                                                }

                                                FinderRevealButton(path: disk.diskURL.path)
                                            }
                                            .padding(14)

                                            if idx < snap.dockerDisks.count - 1 {
                                                Rectangle()
                                                    .fill(AppTheme.dividerLine)
                                                    .frame(height: 1)
                                                    .padding(.leading, 14)
                                            }
                                        }
                                    }
                                    .elevatedCard(padding: 0, cornerRadius: 12)
                                }

                                if snap.isDockerDaemonRunning && !snap.dockerSpaceRows.isEmpty {
                                    VStack(spacing: 0) {
                                        ForEach(Array(snap.dockerSpaceRows.enumerated()), id: \.element.id) { idx, row in
                                            HStack(spacing: 12) {
                                                VStack(alignment: .leading, spacing: 3) {
                                                    HStack(spacing: 8) {
                                                        Text(row.localizedTitle)
                                                            .font(.system(size: 13, weight: .semibold))
                                                            .foregroundStyle(AppTheme.textPrimary)
                                                        if row.isVolumeWarning {
                                                            StatusTagPill(text: "含持久化库数据 · 禁加 --volumes", icon: "exclamationmark.triangle.fill", tone: .amber)
                                                        }
                                                    }
                                                    Text("总数 \(row.totalCount)  ·  活跃中 \(row.activeCount)")
                                                        .font(.system(size: 11.5))
                                                        .foregroundStyle(AppTheme.textSecondary)
                                                }

                                                Spacer()

                                                VStack(alignment: .trailing, spacing: 2) {
                                                    Text("总占用 \(row.sizeText)")
                                                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                                        .monospacedDigit()
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                    Text("可安全回收 \(row.reclaimableText)")
                                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                        .foregroundStyle(row.isVolumeWarning ? AppTheme.ochre : AppTheme.sage)
                                                }
                                            }
                                            .padding(14)

                                            if idx < snap.dockerSpaceRows.count - 1 {
                                                Rectangle()
                                                    .fill(AppTheme.dividerLine)
                                                    .frame(height: 1)
                                                    .padding(.leading, 14)
                                            }
                                        }
                                    }
                                    .elevatedCard(padding: 0, cornerRadius: 12)
                                }

                                HStack(spacing: 10) {
                                    if snap.isDockerDaemonRunning {
                                        Button {
                                            viewModel.showDockerPruneConfirm = true
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "sparkles")
                                                    .font(.system(size: 12, weight: .semibold))
                                                Text(
                                                    viewModel.isRunningDockerPrune
                                                        ? "正在安全清理悬空镜像与构建缓存..."
                                                        : "一键清理悬空镜像与构建缓存（不伤数据卷）"
                                                )
                                            }
                                        }
                                        .buttonStyle(BrandPrimaryButtonStyle())
                                        .disabled(viewModel.isRunningDockerPrune)
                                    } else {
                                        Button {
                                            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Docker.app"))
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "play.fill")
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                Text("启动 Docker.app 查看实时明细")
                                            }
                                        }
                                        .buttonStyle(BrandPrimaryButtonStyle())
                                    }

                                    Button("复制无损瘦身命令") {
                                        viewModel.copyCommandToClipboard("docker image prune -f && docker builder prune -f", label: "Docker 无损瘦身")
                                    }
                                    .buttonStyle(SubtleSecondaryButtonStyle())

                                    Button("复制深度镜像清理命令") {
                                        viewModel.copyCommandToClipboard("docker system prune -a", label: "清理所有未运行容器关联镜像（不含数据卷）")
                                    }
                                    .buttonStyle(SubtleSecondaryButtonStyle())
                                }
                            }
                        }
                    }
                    .padding(24)
                }
            } else {
                Spacer()
            }
        }
        .task {
            if viewModel.simDockerSnapshot == nil {
                await viewModel.runSimulatorsAndDockerScan()
            }
        }
        .confirmationDialog(
            "确认将选中的 \(selectedSimulatorCount) 项模拟器闲置实例或共享缓存移入废纸篓？",
            isPresented: $viewModel.showSimulatorTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（释放 \(ByteFormatter.string(from: selectedSimulatorBytes))）", role: .destructive) {
                Task { await viewModel.executeSelectedSimulatorsMoveToTrash() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("正在运行中的模拟器已自动锁定排除；移入废纸篓的数据如有需要可随时放回原处。")
        }
        .confirmationDialog(
            "确认重置清空模拟器「\(viewModel.pendingEraseSimulator?.name ?? "")」的所有内部数据？",
            isPresented: $viewModel.showEraseSimulatorConfirm,
            titleVisibility: .visible
        ) {
            Button("确认重置净空（不可通过废纸篓还原）", role: .destructive) {
                Task { await viewModel.confirmErasePendingSimulator() }
            }
            Button("取消", role: .cancel) {
                viewModel.pendingEraseSimulator = nil
            }
        } message: {
            Text("该操作调用 xcrun simctl erase 直接将模拟器恢复出厂设置，模拟器内安装的测试应用与本地测试数据将直接抹除且不进入废纸篓。")
        }
        .confirmationDialog(
            "确认执行 Docker 悬空镜像与构建缓存安全清理？",
            isPresented: $viewModel.showDockerPruneConfirm,
            titleVisibility: .visible
        ) {
            Button("执行安全清理 (docker image prune -f && docker builder prune -f)") {
                Task { await viewModel.executeSafeDockerPrune() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅移除无标签悬空镜像与 BuildKit 构建缓存，绝不删除任何有标签镜像、容器或本地 Volumes 数据库卷。")
        }
    }

    private func simTone(_ sim: SimulatorDeviceEntry) -> SemanticTone {
        if sim.isBooted { return .emerald }
        if !sim.isAvailable { return .crimson }
        if (sim.idleDays ?? 0) >= 30 { return .amber }
        return .ocean
    }
}

// MARK: - 开发者工作台专用子组件

private struct FilterStatPill: View {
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

private struct DevCacheRowView: View {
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

// MARK: - 子工作台 D：AI 编辑器多版本旧插件去重 + 本地大模型巡检 (Cursor / VS Code / Ollama / HuggingFace / LM Studio)

private struct AIEditorsAndModelsSubView: View {
    @ObservedObject var viewModel: AppViewModel

    private var effectiveSelection: (count: Int, totalBytes: Int64) {
        guard let snap = viewModel.aiEditorModelSnapshot else { return (0, 0) }
        return AIEditorAndModelScanner.calculateEffectiveSelectedBytes(for: snap)
    }

    var body: some View {
        let snap = viewModel.aiEditorModelSnapshot
        let editorItems = snap?.editorItems ?? []
        let modelItems = snap?.modelEntries ?? []
        let editorTotalBytes = editorItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let modelTotalBytes = modelItems.reduce(Int64(0)) { $0 + $1.displaySizeBytes }

        VStack(spacing: 0) {
            // 顶部快捷操作栏
            HStack(spacing: 12) {
                Label("自动去重 Cursor / VS Code / Windsurf 多版本冗余旧插件，并巡检 Ollama / HuggingFace / LM Studio 模型", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)

                Spacer()

                Button("仅选安全旧插件与悬空碎片") {
                    viewModel.selectSafeAIItemsOnly()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(editorItems.isEmpty && modelItems.isEmpty)

                Button("取消全选") {
                    viewModel.deselectAllAIItems()
                }
                .buttonStyle(SubtleSecondaryButtonStyle())
                .disabled(editorItems.isEmpty && modelItems.isEmpty)

                Button {
                    Task { await viewModel.runAIEditorAndModelsScan() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(viewModel.isScanningAIModels ? "扫描中..." : "刷新巡检")
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(viewModel.isScanningAIModels)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(AppTheme.headerFooterSurface)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(AppTheme.dividerLine)
                    .frame(height: 1)
            }

            if viewModel.isScanningAIModels {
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
                                                viewModel.toggleAIEditorItemSelection(id: item.id)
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
                                                viewModel.toggleLocalAIModelSelection(id: model.id)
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
                buttonTitle: viewModel.isExecutingCleanup ? "正在移入废纸篓..." : "移入废纸篓释放空间",
                isProcessing: viewModel.isExecutingCleanup
            ) {
                viewModel.showAIModelsTrashConfirm = true
            }
        }
        .task {
            if !viewModel.hasScannedAIModelsOnce && !viewModel.isScanningAIModels {
                await viewModel.runAIEditorAndModelsScan()
            }
        }
        .confirmationDialog(
            "确认将已勾选的 \(effectiveSelection.count) 项旧版插件或模型文件移入废纸篓？",
            isPresented: $viewModel.showAIModelsTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("安全移入废纸篓（释放 \(ByteFormatter.string(from: effectiveSelection.totalBytes))）", role: .destructive) {
                Task { await viewModel.executeSelectedAIItemsCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("与其他保留 Ollama 模型共享的底层权重块将自动保留不删除；所有移入废纸篓的条目均可随时在「清理审计日志」一键原位还原。")
        }
    }
}
