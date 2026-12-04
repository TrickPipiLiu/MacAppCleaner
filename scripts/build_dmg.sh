#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# MacAppCleaner 一键 DMG 安装镜像构建脚本
# 输出产物: dist/MacAppCleaner.dmg（内含 MacAppCleaner.app + Applications 拖拽软链）
#
# 用法:
#   ./scripts/build_dmg.sh               # 自动编译最新 Release .app 并打包生成 .dmg
#   ./scripts/build_dmg.sh --skip-build  # 直接复用已有 dist/MacAppCleaner.app 快速生成 .dmg
#   ./scripts/build_dmg.sh --open        # 打包完成后自动挂载打开 DMG 预览拖拽安装界面
# ==============================================================================

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacAppCleaner"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
FINAL_DMG="$DIST_DIR/$APP_NAME.dmg"
PLIST_PATH="$ROOT_DIR/Resources/Info.plist"

SKIP_BUILD=false
OPEN_AFTER=false

for arg in "$@"; do
  case "$arg" in
    --skip-build)
      SKIP_BUILD=true
      ;;
    --open)
      OPEN_AFTER=true
      ;;
    -h|--help)
      echo "用法: ./scripts/build_dmg.sh [--skip-build] [--open]"
      echo "  默认先执行 ./scripts/build_app.sh 编译并自检最新 Release 应用包，再生成 dist/MacAppCleaner.dmg"
      echo "  --skip-build  跳过编译步骤，直接使用已有的 dist/MacAppCleaner.app 制作镜像"
      echo "  --open        生成完成后自动打开 DMG 预览窗口"
      exit 0
      ;;
    *)
      echo "❌ 未知参数: $arg（使用 --help 查看帮助）" >&2
      exit 1
      ;;
  esac
done

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST_PATH" 2>/dev/null || echo "1.0.0")"
VOLUME_NAME="$APP_NAME"
MODULE_CACHE="${TMPDIR:-/tmp}/macappcleaner-clang-module-cache"
mkdir -p "$DIST_DIR" "$MODULE_CACHE"

if [[ "$SKIP_BUILD" == "false" ]] || [[ ! -d "$APP_BUNDLE" ]]; then
  echo "==> [1/5] 构建最新签名版 $APP_NAME.app (v$VERSION)..."
  "$ROOT_DIR/scripts/build_app.sh"
else
  echo "==> [1/5] 复用现有应用包: $APP_BUNDLE (v$VERSION)"
fi

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "❌ 未找到应用包: $APP_BUNDLE" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/macappcleaner-dmg.XXXXXX")"
STAGE_DIR="$WORK_DIR/stage"
RW_DMG="$WORK_DIR/$APP_NAME-rw.dmg"
BG_GENERATOR="$WORK_DIR/generate_dmg_bg.swift"
MOUNT_DIR=""

cleanup() {
  if [[ -n "$MOUNT_DIR" ]] && [[ -d "$MOUNT_DIR" ]]; then
    hdiutil detach "$MOUNT_DIR" -quiet -force >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# 若系统中残留上一次挂载的同名卷标，先安全卸载避免产生 "MacAppCleaner 1" 卷名偏移
if [[ -d "/Volumes/$VOLUME_NAME" ]]; then
  hdiutil detach "/Volumes/$VOLUME_NAME" -quiet -force >/dev/null 2>&1 || true
fi

echo "==> [2/5] 组装 DMG 暂存目录（含 /Applications 拖拽软链与 Retina 引导背景图）..."
mkdir -p "$STAGE_DIR/.background"

# 使用 ditto 完整保留 .app 代码签名、可执行权限与扩展属性
ditto "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"

# 创建指向系统 /Applications 的软链接，支持双击 DMG 后直接向右拖拽安装
ln -s /Applications "$STAGE_DIR/Applications"

# 拷贝应用图标作为 DMG 挂载卷标图标
if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"
fi

# 动态绘制与主界面同色系（Nordic Slate & Royal Indigo）的高清 Retina 拖拽引导背景
cat > "$BG_GENERATOR" <<'SWIFT_EOF'
import AppKit
import CoreGraphics

let outputPath = CommandLine.arguments[1]
let width = 660
let height = 420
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
) else { exit(1) }

let nsCtx = NSGraphicsContext(cgContext: cg, flipped: false)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = nsCtx
cg.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

let bgColors = [
    NSColor(srgbRed: 0.968, green: 0.976, blue: 0.992, alpha: 1.0).cgColor,
    NSColor(srgbRed: 0.928, green: 0.946, blue: 0.982, alpha: 1.0).cgColor
] as CFArray
if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    cg.drawLinearGradient(
        grad,
        start: CGPoint(x: 0, y: height),
        end: CGPoint(x: width, y: 0),
        options: []
    )
}

// 居中圆角白色微透承托卡
let cardRect = CGRect(x: 46, y: 74, width: width - 92, height: 272)
let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 22, yRadius: 22)
NSColor.white.withAlphaComponent(0.80).setFill()
cardPath.fill()
NSColor(srgbRed: 0.216, green: 0.388, blue: 0.922, alpha: 0.14).setStroke()
cardPath.lineWidth = 1.2
cardPath.stroke()

let centerStyle = NSMutableParagraphStyle()
centerStyle.alignment = .center

let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 16, weight: .bold),
    .foregroundColor: NSColor(srgbRed: 0.098, green: 0.118, blue: 0.165, alpha: 1.0),
    .paragraphStyle: centerStyle
]
NSString(string: "MacAppCleaner · 专有深度清理引擎").draw(
    in: CGRect(x: 0, y: height - 54, width: width, height: 26),
    withAttributes: titleAttrs
)

let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
    .foregroundColor: NSColor(srgbRed: 0.376, green: 0.424, blue: 0.502, alpha: 1.0),
    .paragraphStyle: centerStyle
]
NSString(string: "将左侧 MacAppCleaner 拖拽至右侧 Applications 文件夹完成安装").draw(
    in: CGRect(x: 0, y: 30, width: width, height: 22),
    withAttributes: subAttrs
)

// 中央皇家靛蓝拖拽引导箭头
let brandColor = NSColor(srgbRed: 0.216, green: 0.388, blue: 0.922, alpha: 0.86)
brandColor.setStroke()
let arrowShaft = NSBezierPath()
arrowShaft.lineWidth = 3.2
arrowShaft.lineCapStyle = .round
arrowShaft.move(to: NSPoint(x: 294, y: 214))
arrowShaft.line(to: NSPoint(x: 366, y: 214))
arrowShaft.stroke()

let arrowHead = NSBezierPath()
arrowHead.lineWidth = 3.2
arrowHead.lineCapStyle = .round
arrowHead.lineJoinStyle = .round
arrowHead.move(to: NSPoint(x: 354, y: 226))
arrowHead.line(to: NSPoint(x: 368, y: 214))
arrowHead.line(to: NSPoint(x: 354, y: 202))
arrowHead.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let cgImg = cg.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: cgImg)
rep.size = NSSize(width: width, height: height) // 72 DPI 逻辑尺寸（Retina 2x 像素）
guard let pngData = rep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: outputPath))
SWIFT_EOF

swift -module-cache-path "$MODULE_CACHE" "$BG_GENERATOR" "$STAGE_DIR/.background/background.png"

# 预留 36MB 可写余量并使用 HFS+ 文件系统，确保 Finder 写入 .DS_Store 背景与图标坐标稳定持久化
STAGE_KB="$(du -sk "$STAGE_DIR" | awk '{print $1}')"
DMG_SIZE_MB=$(( (STAGE_KB / 1024) + 36 ))

echo "==> [3/5] 创建可读写临时镜像 (${DMG_SIZE_MB}MB) 并配置访达拖拽窗口布局..."
LAYOUT_CONFIGURED=false

if ! hdiutil create \
  -volname "$VOLUME_NAME" \
  -srcfolder "$STAGE_DIR" \
  -size "${DMG_SIZE_MB}m" \
  -fs HFS+ \
  -ov \
  -format UDRW \
  "$RW_DMG" >/dev/null; then
  echo "❌ hdiutil 创建磁盘镜像失败（若在受限沙盒内执行，请切换到系统「终端 / iTerm」直接运行本脚本）。" >&2
  exit 1
fi

ATTACH_OUTPUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DIR="$(echo "$ATTACH_OUTPUT" | awk -F '\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -n "$MOUNT_DIR" ]] && [[ -d "$MOUNT_DIR" ]]; then
  # 激活磁盘卷标自定义图标标志位
  if [[ -f "$MOUNT_DIR/.VolumeIcon.icns" ]]; then
    if command -v SetFile >/dev/null 2>&1; then
      SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
    elif [[ -x /Library/Developer/CommandLineTools/usr/bin/SetFile ]]; then
      /Library/Developer/CommandLineTools/usr/bin/SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
    fi
  fi

  MOUNTED_VOL_NAME="$(basename "$MOUNT_DIR")"
  if osascript <<EOF >/dev/null 2>&1
tell application "Finder"
  tell disk "$MOUNTED_VOL_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {180, 160, 840, 580}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 104
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.png"
    set position of item "$APP_NAME.app" of container window to {185, 205}
    set position of item "Applications" of container window to {475, 205}
    try
      set position of item ".VolumeIcon.icns" of container window to {920, 920}
    end try
    try
      set position of item ".background" of container window to {920, 920}
    end try
    try
      set position of item ".fseventsd" of container window to {920, 920}
    end try
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
  then
    LAYOUT_CONFIGURED=true
  fi

  # 确保权限与缓存落盘后安全卸载临时可写卷
  chmod -Rf go-w "$MOUNT_DIR" >/dev/null 2>&1 || true
  sync
  sleep 1
  hdiutil detach "$MOUNT_DIR" -quiet -force >/dev/null 2>&1 || hdiutil detach "$MOUNT_DIR" -force
  MOUNT_DIR=""
fi

echo "==> [4/5] 压缩转换高密度只读 UDZO 安装镜像..."
TEMP_FINAL_DMG="$WORK_DIR/$APP_NAME-final.dmg"
hdiutil convert "$RW_DMG" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -o "$TEMP_FINAL_DMG" >/dev/null

rm -f "$FINAL_DMG"
mv "$TEMP_FINAL_DMG" "$FINAL_DMG"

echo "==> [5/5] 签名并校验 DMG 镜像完整性..."
codesign --force --sign - "$FINAL_DMG"
hdiutil verify "$FINAL_DMG" >/dev/null

DMG_SIZE="$(du -sh "$FINAL_DMG" | awk '{print $1}')"
DMG_SHA256="$(shasum -a 256 "$FINAL_DMG" | awk '{print $1}')"

echo ""
echo "✅ DMG 安装镜像生成完毕！"
echo "   输出路径 : $FINAL_DMG"
echo "   应用版本 : v$VERSION"
echo "   镜像大小 : $DMG_SIZE"
echo "   窗口布局 : $([[ "$LAYOUT_CONFIGURED" == "true" ]] && echo "已写入 Retina 引导背景与左右拖拽坐标" || echo "已打包 .app 与 Applications 软链")"
echo "   SHA-256  : $DMG_SHA256"

if [[ "$OPEN_AFTER" == "true" ]]; then
  open "$FINAL_DMG"
fi
