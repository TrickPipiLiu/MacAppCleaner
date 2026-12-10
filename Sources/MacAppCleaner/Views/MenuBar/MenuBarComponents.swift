import SwiftUI
import AppKit

/// 菜单栏弹窗专属轻量 UI 状态（与主窗口 AppViewModel 彻底解耦，切换设置/指标 Tab 绝不触发主窗口重绘）
@MainActor
final class MenuBarUIState: ObservableObject {
    @Published var showSettings: Bool = false
    @Published var metricTab: MenuBarMetricTab = .memory
    /// 内存与 CPU 的手动展开态各自独立，避免切 Tab 时状态串扰
    @Published var isMemoryListManuallyExpanded: Bool = false
    @Published var isCPUListManuallyExpanded: Bool = false
    /// 手动刷新 360° 旋转计数与短暂确认微提示
    @Published var refreshSpinTurns: Double = 0
    @Published var justRefreshedNotice: Bool = false
    private var refreshNoticeTask: Task<Void, Never>?

    func shouldExpandTopProcesses(
        for tab: MenuBarMetricTab,
        isPressureElevated: Bool,
        hasPendingAction: Bool
    ) -> Bool {
        let manual = (tab == .memory) ? isMemoryListManuallyExpanded : isCPUListManuallyExpanded
        return isPressureElevated || hasPendingAction || manual
    }

    func toggleManualExpansion(for tab: MenuBarMetricTab) {
        switch tab {
        case .memory:
            isMemoryListManuallyExpanded.toggle()
        case .cpu:
            isCPUListManuallyExpanded.toggle()
        }
    }

    func resetTransientState() {
        showSettings = false
        isMemoryListManuallyExpanded = false
        isCPUListManuallyExpanded = false
        justRefreshedNotice = false
        refreshNoticeTask?.cancel()
        refreshNoticeTask = nil
    }

    func triggerManualRefreshFeedback() {
        refreshSpinTurns += 1
        justRefreshedNotice = true
        refreshNoticeTask?.cancel()
        refreshNoticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            self?.justRefreshedNotice = false
        }
    }

    deinit {
        refreshNoticeTask?.cancel()
    }
}

enum MenuBarMetricTab: Equatable {
    case memory
    case cpu
}

/// 顶部状态胶囊三维综合健康评估（磁盘 × 内存 × CPU 取最高风险等级，杜绝内存告急时顶部仍显示绿色空间充裕）
struct MenuBarOverallHealth: Equatable {
    let badgeText: String
    let icon: String
    let tone: SemanticTone

    static func evaluate(
        diskHealth: DiskHealthLevel,
        isBelowDiskThreshold: Bool,
        memoryPressure: MemoryPressureLevel,
        cpuLoad: CPULoadLevel
    ) -> MenuBarOverallHealth {
        if memoryPressure == .critical {
            return MenuBarOverallHealth(badgeText: "内存告急", icon: "exclamationmark.octagon.fill", tone: .crimson)
        }
        if diskHealth == .critical || isBelowDiskThreshold {
            return MenuBarOverallHealth(badgeText: "空间告急", icon: "exclamationmark.triangle.fill", tone: .crimson)
        }
        if cpuLoad == .high {
            return MenuBarOverallHealth(badgeText: "CPU 高负载", icon: "exclamationmark.triangle.fill", tone: .crimson)
        }
        if memoryPressure == .warning {
            return MenuBarOverallHealth(badgeText: "内存偏高", icon: "exclamationmark.triangle.fill", tone: .amber)
        }
        if cpuLoad == .elevated {
            return MenuBarOverallHealth(badgeText: "CPU 偏高", icon: "exclamationmark.triangle.fill", tone: .amber)
        }
        if diskHealth == .caution {
            return MenuBarOverallHealth(badgeText: "空间偏紧", icon: "exclamationmark.triangle.fill", tone: .amber)
        }
        return MenuBarOverallHealth(badgeText: "运行健康", icon: "checkmark.circle.fill", tone: .emerald)
    }
}

/// 与 AppIcon.icns 完全同源的菜单栏 18×18pt 单色模板图标渲染器（圆角方盾 + 中心四角星，自动适配深浅色菜单栏）
enum BrandMenuBarIconStyle: Hashable {
    case active
    case paused
    case alert
}

enum BrandMenuBarIconFactory {
    private static let lock = NSLock()
    private static var cache: [BrandMenuBarIconStyle: NSImage] = [:]

    static func templateImage(for style: BrandMenuBarIconStyle) -> NSImage {
        lock.lock()
        if let existing = cache[style] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let rendered = renderTemplateImage(style: style)
        lock.lock()
        cache[style] = rendered
        lock.unlock()
        return rendered
    }

    private static func renderTemplateImage(style: BrandMenuBarIconStyle) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let inkColor: NSColor = (style == .paused) ? NSColor.black.withAlphaComponent(0.55) : NSColor.black

            // 1. 圆角方盾外框（与 generate_icon.swift 保持同一几何比例）
            let shieldRect = NSRect(x: 2.0, y: 2.0, width: 14.0, height: 14.0)
            let shieldPath = NSBezierPath(roundedRect: shieldRect, xRadius: 3.6, yRadius: 3.6)
            inkColor.setStroke()
            shieldPath.lineWidth = (style == .paused) ? 1.25 : 1.5
            if style == .paused {
                let dash: [CGFloat] = [2.2, 1.8]
                shieldPath.setLineDash(dash, count: 2, phase: 0)
            }
            shieldPath.stroke()

            // 2. 中心四角星（App 标志性清理星芒）
            let cx: CGFloat = 9.0
            let cy: CGFloat = 9.0
            let outerR: CGFloat = 4.5
            let innerR: CGFloat = 1.25
            let star = NSBezierPath()
            star.move(to: NSPoint(x: cx, y: cy + outerR))
            star.curve(
                to: NSPoint(x: cx + outerR, y: cy),
                controlPoint1: NSPoint(x: cx + innerR, y: cy + innerR),
                controlPoint2: NSPoint(x: cx + innerR, y: cy + innerR)
            )
            star.curve(
                to: NSPoint(x: cx, y: cy - outerR),
                controlPoint1: NSPoint(x: cx + innerR, y: cy - innerR),
                controlPoint2: NSPoint(x: cx + innerR, y: cy - innerR)
            )
            star.curve(
                to: NSPoint(x: cx - outerR, y: cy),
                controlPoint1: NSPoint(x: cx - innerR, y: cy - innerR),
                controlPoint2: NSPoint(x: cx - innerR, y: cy - innerR)
            )
            star.curve(
                to: NSPoint(x: cx, y: cy + outerR),
                controlPoint1: NSPoint(x: cx - innerR, y: cy + innerR),
                controlPoint2: NSPoint(x: cx - innerR, y: cy + innerR)
            )
            star.close()

            if style == .paused {
                star.lineWidth = 1.15
                inkColor.setStroke()
                star.stroke()
            } else {
                inkColor.setFill()
                star.fill()
            }

            // 3. 告警态：右上角镂空隔离环 + 实心警示点，确保在模板单色模式下依然清晰可见
            if style == .alert {
                let badgeCenter = NSPoint(x: 14.8, y: 14.8)
                let cutoutRect = NSRect(x: badgeCenter.x - 3.3, y: badgeCenter.y - 3.3, width: 6.6, height: 6.6)
                NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
                NSBezierPath(ovalIn: cutoutRect).fill()

                NSGraphicsContext.current?.cgContext.setBlendMode(.normal)
                let dotRect = NSRect(x: badgeCenter.x - 2.3, y: badgeCenter.y - 2.3, width: 4.6, height: 4.6)
                NSColor.black.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 右上角菜单栏常驻状态图标与实时剩余容量/内存/CPU 标签（独立订阅监控器，实现零延迟动态刷新）
struct MenuBarStatusLabelView: View {
    @ObservedObject var watcher: TrashWatcher
    @ObservedObject var diskMonitor: DiskSpaceMonitor
    @ObservedObject var memoryMonitor: MemoryPressureMonitor
    @ObservedObject var cpuMonitor: CPUUsageMonitor

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: BrandMenuBarIconFactory.templateImage(for: iconStyle))
            if let statusText = combinedStatusText {
                Text(statusText)
                    .monospacedDigit()
            }
        }
    }

    private var combinedStatusText: String? {
        var parts: [String] = []
        if diskMonitor.showAvailableInMenuBar, diskMonitor.snapshot.totalBytes > 0 {
            parts.append(diskMonitor.snapshot.compactAvailableText)
        }
        if memoryMonitor.showMemoryPercentInMenuBar, memoryMonitor.snapshot.totalBytes > 0 {
            parts.append("内存\(memoryMonitor.snapshot.usedPercentageInt)%")
        }
        if cpuMonitor.showCPUPercentInMenuBar {
            parts.append("CPU \(cpuMonitor.snapshot.totalPercentageInt)%")
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    private var iconStyle: BrandMenuBarIconStyle {
        if diskMonitor.isBelowAlertThreshold
            || diskMonitor.currentHealthLevel == .critical
            || memoryMonitor.snapshot.pressureLevel == .critical
            || cpuMonitor.snapshot.loadLevel == .high {
            return .alert
        }
        return watcher.isMonitoring ? .active : .paused
    }
}

/// 可复用的高颜值圆环磁盘占用率仪表盘（同时供菜单栏悬浮窗与主界面守护页调用）
struct DiskUsageRingGauge: View {
    let usedRatio: Double
    let healthLevel: DiskHealthLevel
    var diameter: CGFloat = 68
    var lineWidth: CGFloat = 7.5

    private var ringColor: Color {
        switch healthLevel {
        case .healthy:  return AppTheme.brand
        case .caution:  return AppTheme.ochre
        case .critical: return AppTheme.danger
        }
    }

    private var secondaryRingColor: Color {
        switch healthLevel {
        case .healthy:  return AppTheme.brandSecondary
        case .caution:  return AppTheme.ochre.opacity(0.82)
        case .critical: return AppTheme.danger.opacity(0.82)
        }
    }

    var body: some View {
        let clamped = min(1.0, max(0.02, usedRatio))
        let pct = Int((min(1.0, max(0.0, usedRatio)) * 100.0).rounded())

        ZStack {
            Circle()
                .stroke(AppTheme.subtleFill, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    AngularGradient(
                        colors: [ringColor, secondaryRingColor, ringColor],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            VStack(spacing: 0) {
                Text("\(pct)%")
                    .font(.system(size: diameter * 0.24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textPrimary)
                Text("已用")
                    .font(.system(size: max(8.5, diameter * 0.145), weight: .medium))
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// 分段三色物理内存压力进度条（清晰区分应用内存、系统联动内存与压缩内存）
struct MemoryPressureSegmentedBar: View {
    let snapshot: SystemMemorySnapshot
    var height: CGFloat = 5.5

    var body: some View {
        let total = max(1.0, Double(snapshot.totalBytes))
        let appFrac = min(1.0, max(0.0, Double(snapshot.appMemoryBytes) / total))
        let wiredFrac = min(max(0.0, 1.0 - appFrac), max(0.0, Double(snapshot.wiredBytes) / total))
        let compFrac = min(max(0.0, 1.0 - appFrac - wiredFrac), max(0.0, Double(snapshot.compressedBytes) / total))

        let appColor: Color = {
            switch snapshot.pressureLevel {
            case .normal:   return AppTheme.sage
            case .warning:  return AppTheme.ochre
            case .critical: return AppTheme.danger
            }
        }()

        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.subtleFill)

                HStack(spacing: 1) {
                    if appFrac > 0.005 {
                        Rectangle()
                            .fill(appColor)
                            .frame(width: max(3, w * appFrac))
                    }
                    if wiredFrac > 0.005 {
                        Rectangle()
                            .fill(AppTheme.brand)
                            .frame(width: max(3, w * wiredFrac))
                    }
                    if compFrac > 0.005 {
                        Rectangle()
                            .fill(AppTheme.brandSecondary)
                            .frame(width: max(3, w * compFrac))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
    }
}

/// 分段双色 CPU 负载进度条（清晰区分用户态与系统态占用）
struct CPULoadSegmentedBar: View {
    let snapshot: SystemCPUSnapshot
    var height: CGFloat = 5.5

    var body: some View {
        let userFrac = min(1.0, max(0.0, snapshot.userUsageRatio))
        let sysFrac = min(max(0.0, 1.0 - userFrac), max(0.0, snapshot.systemUsageRatio))
        let userColor: Color = {
            switch snapshot.loadLevel {
            case .normal:   return AppTheme.sage
            case .elevated: return AppTheme.ochre
            case .high:     return AppTheme.danger
            }
        }()

        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.subtleFill)
                HStack(spacing: 1) {
                    if userFrac > 0.005 {
                        Rectangle()
                            .fill(userColor)
                            .frame(width: max(3, w * userFrac))
                    }
                    if sysFrac > 0.005 {
                        Rectangle()
                            .fill(AppTheme.brand)
                            .frame(width: max(3, w * sysFrac))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
    }
}

/// 内存压力偏高 / 告急时的结构化优化建议卡片（仅给诊断与安全入口，严禁自动清理）
struct MemoryOptimizationAdviceBanner: View {
    let plan: MemoryOptimizationPlan
    let isBusy: Bool
    let onSelectAppsToQuit: () -> Void
    let onRequestPurgeCache: () -> Void
    let onOpenSmartCare: () -> Void

    private var accentColor: Color {
        plan.pressureLevel == .critical ? AppTheme.danger : AppTheme.ochre
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: plan.pressureLevel == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(plan.headline)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 3.5) {
                ForEach(plan.recommendations) { rec in
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: rec.icon)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(rec.isHighPriority ? accentColor : AppTheme.brand)
                            .frame(width: 11, alignment: .center)
                            .padding(.top, 2)

                        Text("\(rec.title)：\(rec.detail)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(AppTheme.sage)
                Text(plan.safetyNotice)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 5.5) {
                if plan.suggestedAppCount > 0 {
                    Button(action: onSelectAppsToQuit) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "checklist")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("勾选应用释放...")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3.5)
                        .foregroundStyle(accentColor)
                        .background(accentColor.opacity(0.13))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }

                if plan.canOfferPurgeFileCache {
                    Button(action: onRequestPurgeCache) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("释放文件缓存...")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3.5)
                        .foregroundStyle(AppTheme.brand)
                        .background(AppTheme.brand.opacity(0.11))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }

                Spacer(minLength: 0)

                Button(action: onOpenSmartCare) {
                    Text("安全体检")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .foregroundStyle(AppTheme.textSecondary)
                        .background(AppTheme.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accentColor.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(accentColor.opacity(0.24), lineWidth: 1)
        }
    }
}

/// 显式防丢数据二次确认抽屉（所有退出或释放缓存动作均必须在此由用户明确点击确认）
struct MemoryCleanupConfirmationPanel: View {
    let confirmation: MemoryCleanupConfirmation
    let topConsumers: [MemoryAppConsumer]
    let isBusy: Bool
    let onToggleBatchApp: (String) -> Void
    let onBringToFront: (MemoryAppConsumer) -> Void
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6.5) {
            switch confirmation {
            case .singleApp(let consumer):
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.shield.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.ochre)
                    Text("确认温和退出「\(consumer.name)」？")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                }

                Text("预计释放约 \(ByteFormatter.string(from: consumer.footprintBytes))。退出前请确认没有未保存的文档、表单或任务；仅发送温和退出信号，绝不强制杀死进程。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Button {
                        onBringToFront(consumer)
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("先切去看看")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3.5)
                        .foregroundStyle(AppTheme.brand)
                        .background(AppTheme.brand.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("将应用切至前台，方便你先检查并保存未提交的内容")

                    Spacer(minLength: 0)

                    Button("取消", action: onCancel)
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(AppTheme.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    Button(action: onConfirm) {
                        Text("确认退出")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(AppTheme.ochre)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }

            case .batchApps(let selectedIDs):
                let selectedConsumers = topConsumers.filter { selectedIDs.contains($0.id) }
                let selectedBytes = selectedConsumers.reduce(Int64(0)) { $0 + $1.footprintBytes }

                HStack(spacing: 6) {
                    Image(systemName: "checklist.checked")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.ochre)
                    Text("勾选要温和退出的应用（默认全不选）")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                }

                VStack(spacing: 4) {
                    ForEach(topConsumers) { appItem in
                        let checked = selectedIDs.contains(appItem.id)
                        HStack(spacing: 6) {
                            CheckToggleBox(isChecked: checked) {
                                onToggleBatchApp(appItem.id)
                            }
                            Image(nsImage: appItem.icon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 16, height: 16)
                            Text(appItem.name)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(ByteFormatter.string(from: appItem.footprintBytes))
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)
                            Button {
                                onBringToFront(appItem)
                            } label: {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 10))
                                    .foregroundStyle(AppTheme.textTertiary)
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help("切至「\(appItem.name)」检查是否有未保存文档")
                            .accessibilityLabel("切换至\(appItem.name)检查未保存文档")
                        }
                    }
                }

                HStack(spacing: 6) {
                    Text(selectedConsumers.isEmpty ? "请先勾选至少 1 个应用" : "预计释放约 \(ByteFormatter.string(from: selectedBytes))")
                        .font(.system(size: 10.5, weight: selectedConsumers.isEmpty ? .regular : .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(selectedConsumers.isEmpty ? AppTheme.textTertiary : AppTheme.ochre)

                    Spacer(minLength: 0)

                    Button("取消", action: onCancel)
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(AppTheme.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    Button(action: onConfirm) {
                        Text("确认退出 (\(selectedConsumers.count))")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(selectedConsumers.isEmpty ? AppTheme.textTertiary : .white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(selectedConsumers.isEmpty ? AppTheme.subtleFill : AppTheme.ochre)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedConsumers.isEmpty || isBusy)
                }

            case .purgeFileCache(let estimatedBytes):
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.brand)
                    Text("确认释放系统文件缓存？")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }

                Text("当前可回收约 \(ByteFormatter.string(from: estimatedBytes))。确认后将请求管理员密码执行原生 purge；不关闭任何软件、不影响未保存数据（释放后约 3～10 秒内其他软件首次读取文件可能略有冷缓存延迟，随后恢复正常）。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Spacer(minLength: 0)

                    Button("取消", action: onCancel)
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(AppTheme.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    Button(action: onConfirm) {
                        Text("确认释放缓存")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(AppTheme.brand)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }
            }
        }
        .padding(8.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(AppTheme.ochre.opacity(0.42), lineWidth: 1.2)
        }
    }
}

struct MemoryLegendDot: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textTertiary)
        }
    }
}

/// 单行 4 列紧凑快捷磁贴（类似 macOS 控制中心快捷入口）
struct MenuBarMiniActionTile: View {
    let icon: String
    let title: String
    let tint: Color
    let tooltip: String
    let action: () -> Void
    @StateObject private var hover = HoverStateBox()

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4.5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(hover.isHovered ? 0.20 : 0.12))
                        .frame(width: 26, height: 26)
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hover.isHovered ? tint : AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(hover.isHovered ? tint.opacity(0.06) : AppTheme.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(hover.isHovered ? tint.opacity(0.35) : AppTheme.borderSubtle, lineWidth: 1)
            }
            .animation(.easeOut(duration: 0.12), value: hover.isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if hover.isHovered != inside { hover.isHovered = inside }
        }
        .help(tooltip)
    }
}

struct MenuBarCompactSwitchRow: View {
    let icon: String
    let iconTint: Color
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(iconTint)
                .frame(width: 20, height: 20)
                .background(iconTint.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))

            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(AppTheme.brand)
        }
    }
}

/// 解决 macOS MenuBarExtra(.window) 展开与切页时的丝滑自适应高度引擎
/// 核心原理：外层布局零竞争动画，由本视图在单次 layout 拿到最终目标高度后，锁定顶边 maxY 贴紧菜单栏，
/// 以单次 Apple 风格减速贝塞尔曲线平滑伸缩窗口底边，杜绝 SwiftUI 与 NSWindow 双重动画互搏导致的抖动与跳帧。
struct MenuBarWindowAutoSizer: NSViewRepresentable {
    let layoutSignature: String

    func makeNSView(context: Context) -> MenuBarAutoSizingNSView {
        MenuBarAutoSizingNSView()
    }

    func updateNSView(_ nsView: MenuBarAutoSizingNSView, context: Context) {
        nsView.scheduleWindowResize()
    }
}

final class MenuBarAutoSizingNSView: NSView {
    private var openedAtUptime: TimeInterval = 0
    private var lastAppliedTargetHeight: CGFloat = 0
    private var resizeScheduled: Bool = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            openedAtUptime = 0
            lastAppliedTargetHeight = 0
            return
        }
        openedAtUptime = ProcessInfo.processInfo.systemUptime
        lastAppliedTargetHeight = 0
        // 首次挂载立即无动画贴齐正确高度，避免弹窗刚打开时出现二次弹跳
        applyWindowResizeIfNeeded(forceImmediate: true)
    }

    override func layout() {
        super.layout()
        scheduleWindowResize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        scheduleWindowResize()
    }

    func scheduleWindowResize() {
        guard !resizeScheduled else { return }
        resizeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.resizeScheduled = false
            self.applyWindowResizeIfNeeded(forceImmediate: false)
        }
    }

    private func applyWindowResizeIfNeeded(forceImmediate: Bool) {
        guard let window else { return }
        let measuredHeight = ceil(bounds.height)
        let measuredWidth = ceil(bounds.width)
        guard measuredHeight > 80, measuredWidth > 120 else { return }

        let maxVisibleHeight = max(320, (window.screen?.visibleFrame.height ?? 820) - 28)
        let clampedHeight = min(measuredHeight, maxVisibleHeight)
        let targetContentSize = NSSize(width: measuredWidth, height: clampedHeight)
        let targetFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize)).size

        // 若目标高度与当前已下发的目标高度一致，直接跳过，避免动画途中被重复打断重启
        if abs(lastAppliedTargetHeight - targetFrameSize.height) <= 0.5,
           abs(window.frame.width - targetFrameSize.width) <= 0.5 {
            return
        }

        let currentFrame = window.frame
        let heightDelta = abs(currentFrame.height - targetFrameSize.height)
        let widthDelta = abs(currentFrame.width - targetFrameSize.width)
        guard heightDelta > 0.5 || widthDelta > 0.5 else {
            lastAppliedTargetHeight = targetFrameSize.height
            return
        }

        // 锁定顶边 maxY 紧贴顶部菜单栏，只让底边平滑伸缩
        let anchoredFrame = NSRect(
            x: currentFrame.origin.x,
            y: currentFrame.maxY - targetFrameSize.height,
            width: targetFrameSize.width,
            height: targetFrameSize.height
        )

        let now = ProcessInfo.processInfo.systemUptime
        let isWithinInitialOpenGrace = (openedAtUptime == 0) || (now - openedAtUptime < 0.12)
        lastAppliedTargetHeight = targetFrameSize.height

        if forceImmediate || isWithinInitialOpenGrace || !window.isVisible {
            window.setFrame(anchoredFrame, display: true, animate: false)
        } else {
            // 单次流畅减速曲线（类似 macOS 控制中心展开/收起手感），绝不与 SwiftUI 布局动画打架
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                context.allowsImplicitAnimation = true
                window.animator().setFrame(anchoredFrame, display: true)
            }
        }
    }
}
