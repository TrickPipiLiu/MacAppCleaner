#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# MacAppCleaner 一键 DMG + 免拦 ZIP 安装包构建脚本（本地与 GitHub Actions CI 统一单轨脚本）
# 输出产物:
#   1. dist/MacAppCleaner.dmg（含 Universal .app + Applications 软链 + 引导背景 + 自定义卷图标 + 图文指南 PDF）
#   2. dist/MacAppCleaner.zip（纯净无 __MACOSX 噪音，双击直解零拦截，内含 .app + Applications + 图文指南 PDF）
#   3. dist/MacAppCleaner.dmg.sha256 & dist/MacAppCleaner.zip.sha256
#
# 可选正式公证环境变量（配置 $99/年 Apple Developer ID 后自动产出 100% 零弹窗公证包）:
#   APPLE_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   APPLE_ID="your@email.com"
#   APPLE_TEAM_ID="TEAMID"
#   APPLE_APP_SPECIFIC_PASSWORD="xxxx-xxxx-xxxx-xxxx"
# ==============================================================================

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacAppCleaner"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
FINAL_DMG="$DIST_DIR/$APP_NAME.dmg"
FINAL_ZIP="$DIST_DIR/$APP_NAME.zip"
PLIST_PATH="$ROOT_DIR/Resources/Info.plist"
GUIDE_PDF_NAME="首次打不开请点我（图文指南）.pdf"

SIGN_IDENTITY="${APPLE_SIGNING_IDENTITY:--}"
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
      echo "  默认先执行 ./scripts/build_app.sh 编译双架构通用版并完成安全自检，再生成 DMG、ZIP 与 SHA-256 校验文件"
      echo "  --skip-build  跳过编译步骤，直接使用已有的 dist/MacAppCleaner.app 制作安装包"
      echo "  --open        生成完成后自动打开 DMG 预览窗口"
      exit 0
      ;;
    *)
      echo "❌ 未知参数: ${arg}（使用 --help 查看帮助）" >&2
      exit 1
      ;;
  esac
done

# 过滤新版 macOS 对 hdiutil 输出的常规废弃提示噪音，保留真实错误与退出码
run_hdiutil() {
  local err_file
  err_file="$(mktemp "${TMPDIR:-/tmp}/hdiutil-err.XXXXXX")"
  if hdiutil "$@" 2>"$err_file"; then
    grep -v -E "is deprecated|use diskutil image" "$err_file" >&2 || true
    rm -f "$err_file"
    return 0
  else
    local code=$?
    cat "$err_file" >&2
    rm -f "$err_file"
    return $code
  fi
}

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST_PATH" 2>/dev/null || echo "1.3.0")"
BUILD_NUM="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST_PATH" 2>/dev/null || echo "6")"
VOLUME_NAME="$APP_NAME"
MODULE_CACHE="${TMPDIR:-/tmp}/macappcleaner-clang-module-cache"
mkdir -p "$DIST_DIR" "$MODULE_CACHE"

if [[ "$SKIP_BUILD" == "false" ]] || [[ ! -d "$APP_BUNDLE" ]]; then
  echo "==> [1/6] 构建最新签名版 $APP_NAME.app (v$VERSION, build $BUILD_NUM)..."
  "$ROOT_DIR/scripts/build_app.sh"
else
  echo "==> [1/6] 复用现有应用包: $APP_BUNDLE (v$VERSION, build $BUILD_NUM)"
fi

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "❌ 未找到应用包: $APP_BUNDLE" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/macappcleaner-dmg.XXXXXX")"
STAGE_DIR="$WORK_DIR/stage"
ZIP_STAGE_DIR="$WORK_DIR/zip-stage/$APP_NAME"
RW_DMG="$WORK_DIR/$APP_NAME-rw.dmg"
MOUNT_DIR=""

cleanup() {
  if [[ -n "$MOUNT_DIR" ]] && [[ -d "$MOUNT_DIR" ]]; then
    hdiutil detach "$MOUNT_DIR" -quiet -force >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

if [[ -d "/Volumes/$VOLUME_NAME" ]]; then
  hdiutil detach "/Volumes/$VOLUME_NAME" -quiet -force >/dev/null 2>&1 || true
fi

echo "==> [2/6] 生成 Retina 防呆引导背景与免拦截《${GUIDE_PDF_NAME}》..."
mkdir -p "$STAGE_DIR/.background" "$ZIP_STAGE_DIR"

swift -module-cache-path "$MODULE_CACHE" \
  "$ROOT_DIR/scripts/generate_dmg_assets.swift" \
  "$STAGE_DIR/.background/background.png" \
  "$STAGE_DIR/$GUIDE_PDF_NAME"

# 注意：不在 STAGE_DIR 阶段提前放入 .VolumeIcon.icns，防止下方 osascript 访达重绘窗口时将其抹除！
ditto --norsrc "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

ditto --norsrc "$APP_BUNDLE" "$ZIP_STAGE_DIR/$APP_NAME.app"
cp "$STAGE_DIR/$GUIDE_PDF_NAME" "$ZIP_STAGE_DIR/$GUIDE_PDF_NAME"
ln -s /Applications "$ZIP_STAGE_DIR/Applications"
xattr -cr "$STAGE_DIR" "$ZIP_STAGE_DIR" 2>/dev/null || true

echo "==> [3/6] 打包纯净无冗余版 $APP_NAME.zip（--norsrc 零 __MACOSX/._* 噪音）..."
rm -f "$FINAL_ZIP"
COPYFILE_DISABLE=1 ditto -c -k --norsrc --keepParent "$ZIP_STAGE_DIR" "$FINAL_ZIP"

STAGE_KB="$(du -sk "$STAGE_DIR" | awk '{print $1}')"
DMG_SIZE_MB=$(( (STAGE_KB / 1024) + 42 ))

echo "==> [4/6] 创建可读写临时镜像 (${DMG_SIZE_MB}MB)、配置访达拖拽布局并注入自定义卷图标..."
if ! run_hdiutil create \
  -volname "$VOLUME_NAME" \
  -srcfolder "$STAGE_DIR" \
  -size "${DMG_SIZE_MB}m" \
  -fs HFS+ \
  -ov \
  -format UDRW \
  "$RW_DMG" >/dev/null; then
  echo "❌ hdiutil 创建磁盘镜像失败（若在受限沙盒环境调用，请在系统「终端 / iTerm」或 GitHub Actions 直接运行本脚本）。" >&2
  exit 1
fi

ATTACH_OUTPUT="$(run_hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DIR="$(echo "$ATTACH_OUTPUT" | awk -F '\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -n "$MOUNT_DIR" ]] && [[ -d "$MOUNT_DIR" ]]; then
  MOUNTED_VOL_NAME="$(basename "$MOUNT_DIR")"

  # 在无头 CI 环境附带 15 秒超时保护，避免 Finder AppleEvents 阻塞构建；桌面环境完整写入 .DS_Store 图标坐标与背景
  APPLESCRIPT_FILE="$WORK_DIR/layout.applescript"
  cat > "$APPLESCRIPT_FILE" <<EOF
tell application "Finder"
  tell disk "$MOUNTED_VOL_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {180, 140, 840, 620}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 96
    set text size of viewOptions to 12
    set background picture of viewOptions to file ".background:background.png"
    set position of item "$APP_NAME.app" of container window to {185, 175}
    set position of item "Applications" of container window to {475, 175}
    set position of item "$GUIDE_PDF_NAME" of container window to {330, 315}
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

  osascript "$APPLESCRIPT_FILE" >/dev/null 2>&1 &
  OSA_PID=$!
  OSA_WAITED=0
  while kill -0 "$OSA_PID" 2>/dev/null; do
    if [[ $OSA_WAITED -ge 15 ]]; then
      kill -9 "$OSA_PID" 2>/dev/null || true
      break
    fi
    sleep 1
    OSA_WAITED=$((OSA_WAITED + 1))
  done
  wait "$OSA_PID" 2>/dev/null || true
  sleep 1

  # 关键修复：必须在 osascript 关闭访达窗口之后、hdiutil detach 之前写入 .VolumeIcon.icns 并开启卷自定义图标位 (C)！
  if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
    cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$MOUNT_DIR/.VolumeIcon.icns"
    xattr -cr "$MOUNT_DIR/.VolumeIcon.icns" 2>/dev/null || true

    SETFILE_BIN=""
    if command -v SetFile >/dev/null 2>&1; then
      SETFILE_BIN="$(command -v SetFile)"
    elif [[ -x /Library/Developer/CommandLineTools/usr/bin/SetFile ]]; then
      SETFILE_BIN="/Library/Developer/CommandLineTools/usr/bin/SetFile"
    elif [[ -x /Applications/Xcode.app/Contents/Developer/Tools/SetFile ]]; then
      SETFILE_BIN="/Applications/Xcode.app/Contents/Developer/Tools/SetFile"
    fi

    if [[ -n "$SETFILE_BIN" ]]; then
      "$SETFILE_BIN" -a C "$MOUNT_DIR" 2>/dev/null || true
      "$SETFILE_BIN" -a V "$MOUNT_DIR/.VolumeIcon.icns" 2>/dev/null || true
    fi
  fi

  chmod -Rf go-w "$MOUNT_DIR" >/dev/null 2>&1 || true
  sync
  sleep 1
  run_hdiutil detach "$MOUNT_DIR" -quiet -force >/dev/null 2>&1 || run_hdiutil detach "$MOUNT_DIR" -force >/dev/null
  MOUNT_DIR=""
fi

echo "==> [5/6] 压缩转换高密度只读 UDZO 安装镜像..."
TEMP_FINAL_DMG="$WORK_DIR/$APP_NAME-final.dmg"
run_hdiutil convert "$RW_DMG" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -o "$TEMP_FINAL_DMG" >/dev/null

rm -f "$FINAL_DMG"
mv "$TEMP_FINAL_DMG" "$FINAL_DMG"
xattr -cr "$FINAL_DMG" 2>/dev/null || true

echo "==> [6/6] 校验镜像完整性并生成 SHA-256 校验清单（无 Developer ID 时保持 DMG 无 Ad-hoc 签名以防挂载拦截）..."
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  echo "   使用 Developer ID 签名 DMG: $SIGN_IDENTITY"
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$FINAL_DMG"
  if [[ -n "${APPLE_ID:-}" ]] && [[ -n "${APPLE_TEAM_ID:-}" ]] && [[ -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
    echo "   正在提交 Apple 官方公证 (notarytool) 并钉入离线票据 (stapler)..."
    xcrun notarytool submit "$FINAL_DMG" \
      --apple-id "$APPLE_ID" \
      --team-id "$APPLE_TEAM_ID" \
      --password "$APPLE_APP_SPECIFIC_PASSWORD" \
      --wait
    xcrun stapler staple "$FINAL_DMG"
  fi
fi

run_hdiutil verify "$FINAL_DMG" >/dev/null

(
  cd "$DIST_DIR"
  shasum -a 256 "$(basename "$FINAL_DMG")" > "$(basename "$FINAL_DMG").sha256"
  shasum -a 256 "$(basename "$FINAL_ZIP")" > "$(basename "$FINAL_ZIP").sha256"
)

DMG_SIZE="$(du -sh "$FINAL_DMG" | awk '{print $1}')"
ZIP_SIZE="$(du -sh "$FINAL_ZIP" | awk '{print $1}')"
DMG_SHA256="$(awk '{print $1}' "$FINAL_DMG.sha256")"
ZIP_SHA256="$(awk '{print $1}' "$FINAL_ZIP.sha256")"

echo ""
echo "✅ 安装包全部生成完毕（v$VERSION, Universal arm64 + x86_64）！"
echo "   DMG 镜像 : $FINAL_DMG ($DMG_SIZE, SHA-256: $DMG_SHA256)"
echo "   ZIP 归档 : $FINAL_ZIP ($ZIP_SIZE, SHA-256: $ZIP_SHA256)"
echo "   校验清单 : $FINAL_DMG.sha256 / $FINAL_ZIP.sha256"
echo "   内置引导 : 已随包内置自定义卷图标、《${GUIDE_PDF_NAME}》与防点错提示背景"

if [[ "$OPEN_AFTER" == "true" ]]; then
  open "$FINAL_DMG"
fi
