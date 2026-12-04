import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outputIcnsPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
let outputURL = URL(fileURLWithPath: outputIcnsPath)

func renderCGImage(pixelSize: Int) -> CGImage? {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let cg = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let nsCtx = NSGraphicsContext(cgContext: cg, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    let s = CGFloat(pixelSize)
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    bgPath.addClip()

    let colors = [
        NSColor(srgbRed: 0.19, green: 0.35, blue: 0.90, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.16, green: 0.56, blue: 0.94, alpha: 1.0).cgColor
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    let shieldRect = rect.insetBy(dx: s * 0.20, dy: s * 0.20)
    let shieldPath = NSBezierPath(roundedRect: shieldRect, xRadius: shieldRect.width * 0.24, yRadius: shieldRect.height * 0.24)
    NSColor.white.withAlphaComponent(0.22).setFill()
    shieldPath.fill()

    NSColor.white.withAlphaComponent(0.92).setStroke()
    shieldPath.lineWidth = max(1.0, s * 0.045)
    shieldPath.stroke()

    let cx = s * 0.5
    let cy = s * 0.5
    let outerR = s * 0.19
    let innerR = s * 0.055
    let star = NSBezierPath()
    star.move(to: NSPoint(x: cx, y: cy + outerR))
    star.curve(to: NSPoint(x: cx + outerR, y: cy), controlPoint1: NSPoint(x: cx + innerR, y: cy + innerR), controlPoint2: NSPoint(x: cx + innerR, y: cy + innerR))
    star.curve(to: NSPoint(x: cx, y: cy - outerR), controlPoint1: NSPoint(x: cx + innerR, y: cy - innerR), controlPoint2: NSPoint(x: cx + innerR, y: cy - innerR))
    star.curve(to: NSPoint(x: cx - outerR, y: cy), controlPoint1: NSPoint(x: cx - innerR, y: cy - innerR), controlPoint2: NSPoint(x: cx - innerR, y: cy - innerR))
    star.curve(to: NSPoint(x: cx, y: cy + outerR), controlPoint1: NSPoint(x: cx - innerR, y: cy + innerR), controlPoint2: NSPoint(x: cx - innerR, y: cy + innerR))
    star.close()
    NSColor.white.setFill()
    star.fill()

    NSGraphicsContext.restoreGraphicsState()
    return cg.makeImage()
}

let sizes = [16, 32, 64, 128, 256, 512, 1024]
var images: [CGImage] = []
for px in sizes {
    if let img = renderCGImage(pixelSize: px) {
        images.append(img)
    }
}

guard let dest = CGImageDestinationCreateWithURL(
    outputURL as CFURL,
    "com.apple.icns" as CFString,
    images.count,
    nil
) else {
    fputs("Failed to create ICNS destination\n", stderr)
    exit(1)
}

for img in images {
    CGImageDestinationAddImage(dest, img, nil)
}

guard CGImageDestinationFinalize(dest) else {
    fputs("Failed to finalize ICNS file\n", stderr)
    exit(1)
}
print("Successfully generated \(outputIcnsPath)")
