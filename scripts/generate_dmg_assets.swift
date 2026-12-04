import AppKit
import CoreGraphics

// 用法: swift scripts/generate_dmg_assets.swift <background_png_out> <guide_pdf_out>
guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: swift generate_dmg_assets.swift <background.png> <guide.pdf>\n", stderr)
    exit(1)
}

let bgOutPath = CommandLine.arguments[1]
let pdfOutPath = CommandLine.arguments[2]

// MARK: - 1. 生成 DMG 拖拽安装窗口 Retina 2x 背景图 (660 x 480)

func renderDMGBackgroundPNG(to path: String) throws {
    let width = 660
    let height = 480
    let scale = 2
    let pxW = width * scale
    let pxH = height * scale

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let cg = CGContext(
        data: nil,
        width: pxW,
        height: pxH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "DMGAssets", code: 1)
    }

    let nsCtx = NSGraphicsContext(cgContext: cg, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    cg.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

    let bgColors = [
        NSColor(srgbRed: 0.972, green: 0.978, blue: 0.992, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.933, green: 0.949, blue: 0.984, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: 0, y: height),
            end: CGPoint(x: width, y: 0),
            options: []
        )
    }

    let centerStyle = NSMutableParagraphStyle()
    centerStyle.alignment = .center

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 16, weight: .bold),
        .foregroundColor: NSColor(srgbRed: 0.098, green: 0.118, blue: 0.165, alpha: 1.0),
        .paragraphStyle: centerStyle
    ]
    NSString(string: "MacAppCleaner · 将左侧图标拖入右侧 Applications 完成安装").draw(
        in: CGRect(x: 20, y: height - 46, width: width - 40, height: 24),
        withAttributes: titleAttrs
    )

    // 上半部拖拽与指南承托白卡
    let cardRect = CGRect(x: 44, y: 108, width: width - 88, height: 314)
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 20, yRadius: 20)
    NSColor.white.withAlphaComponent(0.84).setFill()
    cardPath.fill()
    NSColor(srgbRed: 0.216, green: 0.388, blue: 0.922, alpha: 0.15).setStroke()
    cardPath.lineWidth = 1.2
    cardPath.stroke()

    // 中央拖拽箭头（对应 App {185, 175} -> Applications {475, 175}，flipped=false 下 y = 480 - 175 = 305）
    let brandColor = NSColor(srgbRed: 0.216, green: 0.388, blue: 0.922, alpha: 0.88)
    brandColor.setStroke()
    let arrowY: CGFloat = 305
    let arrowShaft = NSBezierPath()
    arrowShaft.lineWidth = 3.4
    arrowShaft.lineCapStyle = .round
    arrowShaft.move(to: NSPoint(x: 292, y: arrowY))
    arrowShaft.line(to: NSPoint(x: 368, y: arrowY))
    arrowShaft.stroke()

    let arrowHead = NSBezierPath()
    arrowHead.lineWidth = 3.4
    arrowHead.lineCapStyle = .round
    arrowHead.lineJoinStyle = .round
    arrowHead.move(to: NSPoint(x: 355, y: arrowY + 12))
    arrowHead.line(to: NSPoint(x: 370, y: arrowY))
    arrowHead.line(to: NSPoint(x: 355, y: arrowY - 12))
    arrowHead.stroke()

    // 底部醒目小白防呆提示横幅
    let tipRect = CGRect(x: 44, y: 20, width: width - 88, height: 68)
    let tipPath = NSBezierPath(roundedRect: tipRect, xRadius: 14, yRadius: 14)
    NSColor(srgbRed: 1.0, green: 0.975, blue: 0.920, alpha: 0.96).setFill()
    tipPath.fill()
    NSColor(srgbRed: 0.85, green: 0.55, blue: 0.12, alpha: 0.35).setStroke()
    tipPath.lineWidth = 1.1
    tipPath.stroke()

    let tipTitleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .bold),
        .foregroundColor: NSColor(srgbRed: 0.68, green: 0.36, blue: 0.02, alpha: 1.0),
        .paragraphStyle: centerStyle
    ]
    NSString(string: "💡 首次打开若弹窗提示“未打开”：请点「完成」（切勿点移到废纸篓！）").draw(
        in: CGRect(x: 54, y: 55, width: width - 108, height: 20),
        withAttributes: tipTitleAttrs
    )

    let tipSubAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: NSColor(srgbRed: 0.32, green: 0.36, blue: 0.44, alpha: 1.0),
        .paragraphStyle: centerStyle
    ]
    NSString(string: "随后打开「系统设置 → 隐私与安全性」拉到底部点「仍要打开」即可（详见上方图文指南 PDF）").draw(
        in: CGRect(x: 54, y: 30, width: width - 108, height: 18),
        withAttributes: tipSubAttrs
    )

    NSGraphicsContext.restoreGraphicsState()

    guard let cgImg = cg.makeImage() else {
        throw NSError(domain: "DMGAssets", code: 2)
    }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    rep.size = NSSize(width: width, height: height)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "DMGAssets", code: 3)
    }
    try pngData.write(to: URL(fileURLWithPath: path))
}

// MARK: - 2. 使用原生 NSView.dataWithPDF 生成正向矢量可复制文字的《首次打不开请点我（图文指南）.pdf》

final class NoviceGuidePageView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let pageW = bounds.width
        let pageH = bounds.height

        // 页面整体浅灰蓝底色
        NSColor(srgbRed: 0.965, green: 0.973, blue: 0.988, alpha: 1.0).setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: pageW, height: pageH)).fill()

        // 顶部品牌深靛蓝横幅
        let headerRect = CGRect(x: 28, y: 24, width: pageW - 56, height: 78)
        let headerPath = NSBezierPath(roundedRect: headerRect, xRadius: 16, yRadius: 16)
        NSColor(srgbRed: 0.19, green: 0.35, blue: 0.88, alpha: 1.0).setFill()
        headerPath.fill()

        NSString(string: "MacAppCleaner 首次打开 30 秒图文指南（小白必看）").draw(
            in: CGRect(x: 46, y: 38, width: pageW - 92, height: 28),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 19.5, weight: .bold),
                .foregroundColor: NSColor.white
            ]
        )

        NSString(string: "免费开源软件未向苹果缴纳每年 $99 商业证书费，首次启动只需按下面 3 步点一次，之后永久秒开！").draw(
            in: CGRect(x: 46, y: 69, width: pageW - 92, height: 20),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.90)
            ]
        )

        let centerStyle = NSMutableParagraphStyle()
        centerStyle.alignment = .center

        // 中部左卡：模拟苹果弹窗防点错示意卡
        let dialogCard = CGRect(x: 28, y: 118, width: 282, height: 282)
        let dialogPath = NSBezierPath(roundedRect: dialogCard, xRadius: 16, yRadius: 16)
        NSColor.white.setFill()
        dialogPath.fill()
        NSColor(srgbRed: 0.09, green: 0.12, blue: 0.18, alpha: 0.10).setStroke()
        dialogPath.lineWidth = 1
        dialogPath.stroke()

        NSString(string: "⚠️ 看到这个弹窗时怎么点？").draw(
            in: CGRect(x: 40, y: 134, width: 258, height: 22),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 14.5, weight: .bold),
                .foregroundColor: NSColor(srgbRed: 0.10, green: 0.12, blue: 0.18, alpha: 1.0),
                .paragraphStyle: centerStyle
            ]
        )

        let mockBox = CGRect(x: 48, y: 166, width: 242, height: 150)
        let mockPath = NSBezierPath(roundedRect: mockBox, xRadius: 14, yRadius: 14)
        NSColor(srgbRed: 0.95, green: 0.96, blue: 0.97, alpha: 1.0).setFill()
        mockPath.fill()
        NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.12).setStroke()
        mockPath.stroke()

        NSString(string: "未打开 “MacAppCleaner”\nApple 无法验证是否包含恶意软件...").draw(
            in: CGRect(x: 58, y: 186, width: 222, height: 48),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.15, green: 0.17, blue: 0.22, alpha: 1.0),
                .paragraphStyle: centerStyle
            ]
        )

        // 左按钮：「完成」（绿色高亮框）
        let doneBtn = CGRect(x: 60, y: 254, width: 100, height: 34)
        let donePath = NSBezierPath(roundedRect: doneBtn, xRadius: 10, yRadius: 10)
        NSColor(srgbRed: 0.88, green: 0.97, blue: 0.91, alpha: 1.0).setFill()
        donePath.fill()
        NSColor(srgbRed: 0.08, green: 0.62, blue: 0.36, alpha: 1.0).setStroke()
        donePath.lineWidth = 2.2
        donePath.stroke()

        NSString(string: "完成").draw(
            in: CGRect(x: 60, y: 263, width: 100, height: 20),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .bold),
                .foregroundColor: NSColor(srgbRed: 0.06, green: 0.48, blue: 0.28, alpha: 1.0),
                .paragraphStyle: centerStyle
            ]
        )

        // 右按钮：「移到废纸篓」（红色警示框）
        let trashBtn = CGRect(x: 170, y: 254, width: 108, height: 34)
        let trashPath = NSBezierPath(roundedRect: trashBtn, xRadius: 10, yRadius: 10)
        NSColor(srgbRed: 0.99, green: 0.91, blue: 0.91, alpha: 1.0).setFill()
        trashPath.fill()
        NSColor(srgbRed: 0.85, green: 0.22, blue: 0.26, alpha: 1.0).setStroke()
        trashPath.lineWidth = 1.6
        trashPath.stroke()

        NSString(string: "移到废纸篓").draw(
            in: CGRect(x: 170, y: 263, width: 108, height: 20),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor(srgbRed: 0.78, green: 0.18, blue: 0.22, alpha: 1.0),
                .paragraphStyle: centerStyle
            ]
        )

        NSString(string: "✅ 点左边「完成」   ❌ 别点移到废纸篓").draw(
            in: CGRect(x: 38, y: 334, width: 262, height: 22),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                .foregroundColor: NSColor(srgbRed: 0.12, green: 0.16, blue: 0.24, alpha: 1.0),
                .paragraphStyle: centerStyle
            ]
        )
        NSString(string: "（若不小心点了移到废纸篓，重新拖入即可）").draw(
            in: CGRect(x: 38, y: 360, width: 262, height: 20),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor(srgbRed: 0.45, green: 0.50, blue: 0.58, alpha: 1.0),
                .paragraphStyle: centerStyle
            ]
        )

        // 中部右卡：纯鼠标 3 步解锁流程
        let stepsCard = CGRect(x: 326, y: 118, width: 326, height: 282)
        let stepsPath = NSBezierPath(roundedRect: stepsCard, xRadius: 16, yRadius: 16)
        NSColor.white.setFill()
        stepsPath.fill()
        NSColor(srgbRed: 0.09, green: 0.12, blue: 0.18, alpha: 0.10).setStroke()
        stepsPath.lineWidth = 1
        stepsPath.stroke()

        let steps: [(num: String, title: String, desc: String)] = [
            ("1", "拖入 Applications 并双击打开", "把 MacAppCleaner 拖进右侧 Applications 文件夹，然后在「访达 → 应用程序」或启动台里双击它。"),
            ("2", "弹窗点击左边的「完成」", "出现未验证提示框时，点击左侧灰色的「完成」按钮（切勿点蓝色的移到废纸篓）。"),
            ("3", "系统设置 → 隐私与安全性 → 仍要打开", "点屏幕左上角  苹果图标 →「系统设置」→「隐私与安全性」，拉到最底部点「仍要打开」并验证密码。")
        ]

        var curY: CGFloat = 136
        for step in steps {
            let badgeRect = CGRect(x: 344, y: curY, width: 26, height: 26)
            NSColor(srgbRed: 0.21, green: 0.38, blue: 0.92, alpha: 0.14).setFill()
            NSBezierPath(ovalIn: badgeRect).fill()

            NSString(string: step.num).draw(
                in: CGRect(x: 344, y: curY + 4, width: 26, height: 18),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .bold),
                    .foregroundColor: NSColor(srgbRed: 0.21, green: 0.38, blue: 0.92, alpha: 1.0),
                    .paragraphStyle: centerStyle
                ]
            )

            NSString(string: step.title).draw(
                in: CGRect(x: 380, y: curY + 3, width: 256, height: 20),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
                    .foregroundColor: NSColor(srgbRed: 0.10, green: 0.12, blue: 0.18, alpha: 1.0)
                ]
            )

            NSString(string: step.desc).draw(
                in: CGRect(x: 380, y: curY + 25, width: 254, height: 54),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 11.5),
                    .foregroundColor: NSColor(srgbRed: 0.36, green: 0.41, blue: 0.49, alpha: 1.0)
                ]
            )
            curY += 86
        }

        // 底部快捷口令卡
        let bottomCard = CGRect(x: 28, y: 416, width: pageW - 56, height: 118)
        let bottomPath = NSBezierPath(roundedRect: bottomCard, xRadius: 16, yRadius: 16)
        NSColor.white.setFill()
        bottomPath.fill()
        NSColor(srgbRed: 0.21, green: 0.38, blue: 0.92, alpha: 0.18).setStroke()
        bottomPath.lineWidth = 1.1
        bottomPath.stroke()

        NSString(string: "🚀 更省事的方法：按 ⌘+空格 搜「终端」，粘贴下面这一行回车，一键解除限制并自动打开软件：").draw(
            in: CGRect(x: 46, y: 432, width: pageW - 92, height: 20),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .bold),
                .foregroundColor: NSColor(srgbRed: 0.12, green: 0.16, blue: 0.24, alpha: 1.0)
            ]
        )

        let codeBox = CGRect(x: 46, y: 458, width: pageW - 92, height: 36)
        let codePath = NSBezierPath(roundedRect: codeBox, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0).setFill()
        codePath.fill()

        NSString(string: "xattr -cr /Applications/MacAppCleaner.app && open /Applications/MacAppCleaner.app").draw(
            in: CGRect(x: 56, y: 469, width: pageW - 112, height: 20),
            withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 10.6, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.45, green: 0.88, blue: 0.68, alpha: 1.0)
            ]
        )

        NSString(string: "（可直接用鼠标选中上面这行绿色命令，按 ⌘+C 复制，打开「终端」按 ⌘+V 粘贴回车即可！）").draw(
            in: CGRect(x: 46, y: 502, width: pageW - 92, height: 18),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor(srgbRed: 0.45, green: 0.50, blue: 0.58, alpha: 1.0)
            ]
        )
    }
}

func renderNoviceGuidePDF(to path: String) throws {
    let view = NoviceGuidePageView(frame: NSRect(x: 0, y: 0, width: 680, height: 558))
    let pdfData = view.dataWithPDF(inside: view.bounds)
    try pdfData.write(to: URL(fileURLWithPath: path))
}

do {
    try renderDMGBackgroundPNG(to: bgOutPath)
    try renderNoviceGuidePDF(to: pdfOutPath)
} catch {
    fputs("Failed to generate DMG assets: \(error)\n", stderr)
    exit(1)
}
