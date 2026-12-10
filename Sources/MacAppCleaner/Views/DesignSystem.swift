import SwiftUI
import AppKit

// MARK: - 全局自适应高级配色体系（Nordic Slate & Royal Indigo · 自动适配浅色与深色外观）

enum AppTheme {

    private static func dynamicColor(light: (CGFloat, CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
    }

    // 三级中性背景层次（85% 视觉面积保持纯净克制）
    /// 左侧导航栏画布底色
    static let sidebarBackground = dynamicColor(
        light: (0.945, 0.955, 0.973, 1.0), // #F1F4F8 冷调雾白
        dark:  (0.090, 0.098, 0.118, 1.0)  // #17191E 深曜石灰
    )

    /// 右侧主内容区画布底色
    static let canvasBackground = dynamicColor(
        light: (0.973, 0.978, 0.988, 1.0), // #F8FAFC 瓷白画布
        dark:  (0.118, 0.129, 0.157, 1.0)  // #1E2128 石墨底色
    )

    /// 顶部栏与底部悬浮栏纯净底色
    static let headerFooterSurface = dynamicColor(
        light: (0.988, 0.991, 0.996, 1.0), // #FCFDFF
        dark:  (0.133, 0.145, 0.176, 1.0)  // #22252D
    )

    /// 悬浮卡片表面底色
    static let cardSurface = dynamicColor(
        light: (1.000, 1.000, 1.000, 1.0), // #FFFFFF 纯白卡片
        dark:  (0.157, 0.173, 0.208, 1.0)  // #282C35 提亮层卡片
    )

    /// 选中态卡片轻底色
    static let selectedCardSurface = dynamicColor(
        light: (0.231, 0.400, 0.961, 0.09),
        dark:  (0.345, 0.510, 1.000, 0.18)
    )

    /// 凹陷槽位 / 分段标签轨道底色
    static let subtleFill = dynamicColor(
        light: (0.918, 0.931, 0.955, 1.0), // #EAEFF4
        dark:  (0.192, 0.212, 0.255, 1.0)  // #313641
    )

    /// 精细分割线与卡片描边色
    static let borderSubtle = dynamicColor(
        light: (0.090, 0.120, 0.180, 0.075),
        dark:  (1.000, 1.000, 1.000, 0.080)
    )

    static let dividerLine = dynamicColor(
        light: (0.090, 0.120, 0.180, 0.090),
        dark:  (1.000, 1.000, 1.000, 0.090)
    )

    // 文字对比层级
    static let textPrimary = dynamicColor(
        light: (0.098, 0.118, 0.165, 1.0), // #191E2A 深邃蓝黑
        dark:  (0.945, 0.957, 0.976, 1.0)  // #F1F4F9 柔和亮白
    )

    static let textSecondary = dynamicColor(
        light: (0.376, 0.424, 0.502, 1.0), // #606C80 沉稳灰蓝
        dark:  (0.608, 0.655, 0.733, 1.0)  // #9BA7BB
    )

    static let textTertiary = dynamicColor(
        light: (0.533, 0.580, 0.655, 1.0), // #8894A7
        dark:  (0.467, 0.514, 0.592, 1.0)  // #778397
    )

    // 主品牌与克制语义色（低眩光设计师调色，告别刺眼纯红纯绿纯橙）
    /// 主品牌皇家靛蓝
    static let brand = dynamicColor(
        light: (0.216, 0.388, 0.922, 1.0), // #3763EB
        dark:  (0.380, 0.545, 0.992, 1.0)  // #618BFD
    )

    static let brandSecondary = dynamicColor(
        light: (0.145, 0.545, 0.898, 1.0), // #258BE5
        dark:  (0.278, 0.667, 0.969, 1.0)  // #47AAF7
    )

    /// 安全 / 已保护 / 通过（松石翠绿）
    static let sage = dynamicColor(
        light: (0.075, 0.545, 0.392, 1.0), // #138B64
        dark:  (0.208, 0.776, 0.569, 1.0)  // #35C691
    )

    /// 提示 / 待核实 / 历史残留（暖琥珀金）
    static let ochre = dynamicColor(
        light: (0.745, 0.443, 0.039, 1.0), // #BE710A
        dark:  (0.945, 0.663, 0.220, 1.0)  // #F1A938
    )

    /// 清理动作 / 失效项（克制珊瑚绯红）
    static let danger = dynamicColor(
        light: (0.812, 0.216, 0.278, 1.0), // #CF3747
        dark:  (0.933, 0.365, 0.420, 1.0)  // #EE5D6B
    )

    /// 统一顶栏高度（左右两栏严格在 84pt 处贯通对齐！）
    static let topBarHeight: CGFloat = 84
}

// MARK: - 语义色调映射

enum SemanticTone {
    case accent
    case emerald
    case ocean
    case amber
    case crimson
    case violet
    case slate

    var foreground: Color {
        switch self {
        case .accent, .ocean, .violet:
            return AppTheme.brand
        case .emerald:
            return AppTheme.sage
        case .amber:
            return AppTheme.ochre
        case .crimson:
            return AppTheme.danger
        case .slate:
            return AppTheme.textSecondary
        }
    }

    var softBackground: Color {
        switch self {
        case .accent, .ocean, .violet:
            return AppTheme.brand.opacity(0.11)
        case .emerald:
            return AppTheme.sage.opacity(0.11)
        case .amber:
            return AppTheme.ochre.opacity(0.12)
        case .crimson:
            return AppTheme.danger.opacity(0.11)
        case .slate:
            return AppTheme.subtleFill
        }
    }

    var borderStroke: Color {
        switch self {
        case .slate:
            return AppTheme.borderSubtle
        default:
            return foreground.opacity(0.18)
        }
    }
}

// MARK: - 定制像素级对齐分段标签栏（彻底解决原生 Segmented Picker 文字挤压与基线偏位）

// MARK: - 全局轻量悬停状态盒与微交互修饰器（全程零 @State 宏，兼容 CommandLineTools 构建）

final class HoverStateBox: ObservableObject {
    var isHovered: Bool = false {
        willSet {
            if newValue != isHovered {
                objectWillChange.send()
            }
        }
    }
}

struct InteractiveHoverModifier: ViewModifier {
    let cornerRadius: CGFloat
    let hoverFill: Color
    let hoverBorder: Color
    let isEnabled: Bool
    @StateObject private var hoverState = HoverStateBox()

    func body(content: Content) -> some View {
        let active = isEnabled && hoverState.isHovered
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(hoverFill)
                    .opacity(active ? 1.0 : 0.0)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(hoverBorder, lineWidth: 1)
                    .opacity(active ? 1.0 : 0.0)
            }
            .animation(.easeOut(duration: 0.10), value: active)
            .onHover { inside in
                hoverState.isHovered = inside
            }
    }
}

extension View {
    func interactiveHover(
        cornerRadius: CGFloat = 9,
        hoverFill: Color = AppTheme.subtleFill.opacity(0.75),
        hoverBorder: Color = AppTheme.borderSubtle,
        isEnabled: Bool = true
    ) -> some View {
        modifier(
            InteractiveHoverModifier(
                cornerRadius: cornerRadius,
                hoverFill: hoverFill,
                hoverBorder: hoverBorder,
                isEnabled: isEnabled
            )
        )
    }
}

struct SegmentedTabStrip<Item: Identifiable & Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let titleProvider: (Item) -> String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                let isSelected = (selection == item)
                Button {
                    selection = item
                } label: {
                    Text(titleProvider(item))
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? AppTheme.brand : AppTheme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(AppTheme.cardSurface)
                                    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
                                    }
                            }
                        }
                        .interactiveHover(
                            cornerRadius: 7,
                            hoverFill: AppTheme.cardSurface.opacity(0.55),
                            hoverBorder: .clear,
                            isEnabled: !isSelected
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(AppTheme.subtleFill)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - 高质感定制按钮样式（含悬停提亮与按压微反馈）

struct BrandPrimaryButtonStyle: ButtonStyle {
    var isDestructive: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        BrandPrimaryButtonBody(
            label: configuration.label,
            isPressed: configuration.isPressed,
            isDestructive: isDestructive,
            isEnabled: isEnabled
        )
    }
}

private struct BrandPrimaryButtonBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    let isDestructive: Bool
    let isEnabled: Bool
    @StateObject private var hoverState = HoverStateBox()

    var body: some View {
        let baseStart = isDestructive ? AppTheme.danger : AppTheme.brand
        let baseEnd = isDestructive ? AppTheme.danger.opacity(0.88) : AppTheme.brandSecondary

        label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(isEnabled ? Color.white : AppTheme.textTertiary)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background {
                if isEnabled {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [baseStart, baseEnd],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .brightness(isPressed ? -0.06 : (hoverState.isHovered ? 0.05 : 0.0))
                        .shadow(
                            color: baseStart.opacity(hoverState.isHovered ? 0.34 : 0.22),
                            radius: hoverState.isHovered ? 6 : 4,
                            y: 2
                        )
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppTheme.subtleFill)
                }
            }
            .scaleEffect(isPressed && isEnabled ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: hoverState.isHovered)
            .animation(.easeOut(duration: 0.08), value: isPressed)
            .onHover { inside in
                hoverState.isHovered = inside
            }
            .layoutPriority(1)
    }
}

struct SubtleSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        SubtleSecondaryButtonBody(
            label: configuration.label,
            isPressed: configuration.isPressed,
            isEnabled: isEnabled
        )
    }
}

private struct SubtleSecondaryButtonBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    let isEnabled: Bool
    @StateObject private var hoverState = HoverStateBox()

    var body: some View {
        label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isEnabled ? AppTheme.textPrimary : AppTheme.textTertiary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isPressed
                            ? AppTheme.subtleFill
                            : (hoverState.isHovered && isEnabled ? AppTheme.subtleFill.opacity(0.65) : AppTheme.cardSurface)
                    )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        hoverState.isHovered && isEnabled ? AppTheme.brand.opacity(0.32) : AppTheme.borderSubtle,
                        lineWidth: 1
                    )
            }
            .animation(.easeOut(duration: 0.12), value: hoverState.isHovered)
            .onHover { inside in
                hoverState.isHovered = inside
            }
            .layoutPriority(1)
    }
}

// MARK: - 状态感知勾选策略胶囊（消除幂等点击无反馈：命中当前策略自动高亮对勾，重复点击提供轻脉冲确认）

@MainActor
private final class PresetPulseBox: ObservableObject {
    @Published var isPulsing: Bool = false
    private var resetTask: Task<Void, Never>?

    func triggerPulse() {
        resetTask?.cancel()
        isPulsing = true
        resetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            self?.isPulsing = false
        }
    }

    deinit {
        resetTask?.cancel()
    }
}

struct SelectionPresetChip: View {
    let title: String
    var activeTitle: String? = nil
    var count: Int? = nil
    let isActive: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    @StateObject private var hoverState = HoverStateBox()
    @StateObject private var pulseBox = PresetPulseBox()

    private var displayTitle: String {
        let base = isActive ? (activeTitle ?? title) : title
        if let count, count > 0 {
            return "\(base) (\(count))"
        }
        return base
    }

    var body: some View {
        Button {
            if isActive {
                pulseBox.triggerPulse()
            }
            action()
        } label: {
            HStack(spacing: 5) {
                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppTheme.brand)
                }
                Text(displayTitle)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(
                isDisabled
                    ? AppTheme.textTertiary
                    : (isActive ? AppTheme.brand : AppTheme.textPrimary)
            )
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isActive
                            ? AppTheme.brand.opacity(pulseBox.isPulsing ? 0.22 : 0.11)
                            : (hoverState.isHovered && !isDisabled ? AppTheme.subtleFill.opacity(0.65) : AppTheme.cardSurface)
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isActive
                            ? AppTheme.brand.opacity(pulseBox.isPulsing ? 0.65 : 0.35)
                            : (hoverState.isHovered && !isDisabled ? AppTheme.brand.opacity(0.32) : AppTheme.borderSubtle),
                        lineWidth: isActive ? 1.15 : 1
                    )
            }
            .scaleEffect(pulseBox.isPulsing ? 1.035 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hoverState.isHovered)
            .animation(.easeOut(duration: 0.14), value: isActive)
            .animation(.spring(response: 0.22, dampingFraction: 0.68), value: pulseBox.isPulsing)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { inside in
            hoverState.isHovered = inside
        }
        .layoutPriority(1)
    }
}

// MARK: - 统一语义胶囊徽章

struct StatusTagPill: View {
    let text: String
    var icon: String? = nil
    var tone: SemanticTone = .slate

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 2.5)
        .foregroundStyle(tone.foreground)
        .background(tone.softBackground)
        .overlay {
            Capsule()
                .strokeBorder(tone.borderStroke, lineWidth: 0.8)
        }
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 精致圆角复选框

struct CheckToggleBox: View {
    let isChecked: Bool
    var isLocked: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLocked {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AppTheme.sage.opacity(0.14))
                        .frame(width: 19, height: 19)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(AppTheme.sage)
                } else if isChecked {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AppTheme.brand)
                        .frame(width: 19, height: 19)
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AppTheme.cardSurface)
                        .frame(width: 19, height: 19)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(AppTheme.textTertiary.opacity(0.45), lineWidth: 1.2)
                        }
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
        .accessibilityLabel(isLocked ? "受保护项（已锁定）" : "选择清理项")
        .accessibilityValue(isLocked ? "已锁定" : (isChecked ? "已勾选" : "未勾选"))
    }
}

// MARK: - 现代感圆角搜索输入框

struct ModernSearchField: View {
    let placeholder: String
    @Binding var text: String
    var width: CGFloat? = nil
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isFocused ? AppTheme.brand : AppTheme.textTertiary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(AppTheme.textPrimary)
                .focused($isFocused)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索关键词")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .frame(
            minWidth: width.map { min($0, 140) },
            idealWidth: width,
            maxWidth: width
        )
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isFocused ? AppTheme.brand.opacity(0.55) : AppTheme.borderSubtle,
                    lineWidth: isFocused ? 1.3 : 1
                )
        }
        .animation(.easeOut(duration: 0.14), value: isFocused)
        .onReceive(NotificationCenter.default.publisher(for: .requestFocusSearchField)) { _ in
            isFocused = true
        }
    }
}

// MARK: - 访达定位轻按钮

struct FinderRevealButton: View {
    let path: String
    var tooltip: String = "在访达中定位"
    @StateObject private var hoverState = HoverStateBox()

    var body: some View {
        Button {
            PermissionManager.revealInFinder(path: path)
        } label: {
            Image(systemName: "arrow.up.forward.square")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hoverState.isHovered ? AppTheme.brand : AppTheme.textSecondary)
                .frame(width: 28, height: 28)
                .background(hoverState.isHovered ? AppTheme.brand.opacity(0.12) : AppTheme.subtleFill.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .animation(.easeOut(duration: 0.12), value: hoverState.isHovered)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoverState.isHovered = inside
        }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

// MARK: - 空间占用比例进度条

struct ProportionalVolumeBar: View {
    let value: Int64
    let maxTotal: Int64
    var tint: Color = AppTheme.brand

    private var ratio: CGFloat {
        guard maxTotal > 0, value > 0 else { return 0 }
        let raw = CGFloat(value) / CGFloat(maxTotal)
        return min(1.0, max(0.04, raw))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.subtleFill)
                if value > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: geo.size.width * ratio)
                }
            }
        }
        .frame(height: 4)
    }
}

// MARK: - 顶栏交互控件矩形注册表（供窗口级 NSEvent 监听器精确放行右上角按钮、菜单与搜索框）

final class TitleBarInteractiveRegistry {
    static let shared = TitleBarInteractiveRegistry()
    private let views = NSHashTable<NSView>.weakObjects()

    private init() {}

    func register(_ view: NSView) {
        views.add(view)
    }

    func unregister(_ view: NSView) {
        views.remove(view)
    }

    func contains(windowPoint: NSPoint, in window: NSWindow) -> Bool {
        for view in views.allObjects {
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor else { continue }
            let rectInWindow = view.convert(view.bounds, to: nil)
            if rectInWindow.width > 2,
               rectInWindow.height > 2,
               rectInWindow.insetBy(dx: -4, dy: -4).contains(windowPoint) {
                return true
            }
        }
        return false
    }
}

struct TitleBarInteractiveRegionProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleBarExcludeProbeNSView {
        TitleBarExcludeProbeNSView()
    }

    func updateNSView(_ nsView: TitleBarExcludeProbeNSView, context: Context) {}
}

final class TitleBarExcludeProbeNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            TitleBarInteractiveRegistry.shared.register(self)
        } else {
            TitleBarInteractiveRegistry.shared.unregister(self)
        }
    }
}

struct PageHeroHeader<TrailingContent: View>: View {
    let icon: String
    let iconTone: SemanticTone
    let title: String
    let subtitle: String
    @ViewBuilder let trailing: () -> TrailingContent

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(iconTone.softBackground)
                        .frame(width: 40, height: 40)
                        .overlay {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(iconTone.borderStroke, lineWidth: 1)
                        }

                    Image(systemName: icon)
                        .font(.system(size: 17.5, weight: .semibold))
                        .foregroundStyle(iconTone.foreground)
                }
                .fixedSize()

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
            }
            .layoutPriority(0)

            trailing()
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(2)
                .background(TitleBarInteractiveRegionProbe())
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .frame(height: AppTheme.topBarHeight)
        .background(AppTheme.headerFooterSurface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(height: 1)
        }
    }
}

// MARK: - 顶部紧凑指标统计卡

struct MetricSummaryCard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let tone: SemanticTone

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tone.softBackground)
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tone.foreground)
            }
            .fixedSize()

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.18), value: value)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(AppTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.025), radius: 5, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
        }
    }
}

// MARK: - 统一底部操作确认底栏

struct StickyActionFooter: View {
    let safetyHint: String
    let selectedCount: Int
    let selectedBytes: Int64
    let buttonTitle: String
    var isProcessing: Bool = false
    var isDestructive: Bool = true
    var buttonIcon: String = "trash.fill"
    let onExecute: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(AppTheme.sage)
                    .fixedSize()
                Text(safetyHint)
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(0)

            HStack(spacing: 10) {
                if selectedCount > 0 {
                    HStack(spacing: 6) {
                        Text("已选 \(selectedCount) 项")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                        Text(ByteFormatter.string(from: selectedBytes))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.brand)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(AppTheme.brand.opacity(0.10))
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }

                Button(action: onExecute) {
                    HStack(spacing: 7) {
                        if isProcessing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: buttonIcon)
                                .font(.system(size: 12, weight: .semibold))
                        }
                        Text(buttonTitle)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(BrandPrimaryButtonStyle(isDestructive: isDestructive))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(selectedCount == 0 || isProcessing)
            }
            .layoutPriority(2)
        }
        .padding(.horizontal, 22)
        .frame(height: 62)
        .background(AppTheme.headerFooterSurface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppTheme.dividerLine)
                .frame(height: 1)
        }
    }
}

// MARK: - 卡片表面修饰器

struct ElevatedCardModifier: ViewModifier {
    var padding: CGFloat = 14
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(AppTheme.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.025), radius: 5, y: 2)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.borderSubtle, lineWidth: 1)
            }
    }
}

extension View {
    func elevatedCard(padding: CGFloat = 14, cornerRadius: CGFloat = 12) -> some View {
        modifier(ElevatedCardModifier(padding: padding, cornerRadius: cornerRadius))
    }
}

// MARK: - 统一品牌应用图标（与 AppIcon.icns / 菜单栏模板图标 100% 同源：圆角方盾 + 四角星）

struct BrandSparkleStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let outerR = min(rect.width, rect.height) * 0.5
        let innerR = outerR * 0.29

        var path = Path()
        path.move(to: CGPoint(x: cx, y: cy - outerR))
        path.addQuadCurve(to: CGPoint(x: cx + outerR, y: cy), control: CGPoint(x: cx + innerR, y: cy - innerR))
        path.addQuadCurve(to: CGPoint(x: cx, y: cy + outerR), control: CGPoint(x: cx + innerR, y: cy + innerR))
        path.addQuadCurve(to: CGPoint(x: cx - outerR, y: cy), control: CGPoint(x: cx - innerR, y: cy + innerR))
        path.addQuadCurve(to: CGPoint(x: cx, y: cy - outerR), control: CGPoint(x: cx - innerR, y: cy - innerR))
        path.closeSubpath()
        return path
    }
}

struct BrandAppIconMark: View {
    var size: CGFloat = 34

    var body: some View {
        let outerRadius = size * 0.24
        let shieldSize = size * 0.56
        let shieldRadius = shieldSize * 0.24
        let starSize = size * 0.40

        ZStack {
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.19, green: 0.35, blue: 0.90),
                            Color(red: 0.16, green: 0.56, blue: 0.94)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: shieldRadius, style: .continuous)
                .fill(Color.white.opacity(0.22))
                .frame(width: shieldSize, height: shieldSize)
                .overlay {
                    RoundedRectangle(cornerRadius: shieldRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.92), lineWidth: max(1.0, size * 0.048))
                }

            BrandSparkleStarShape()
                .fill(Color.white)
                .frame(width: starSize, height: starSize)
        }
        .frame(width: size, height: size)
    }
}
