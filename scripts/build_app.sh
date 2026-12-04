#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacAppCleaner"
DIST_DIR="$ROOT_DIR/dist"
FINAL_APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

# 可选环境变量：若配置了付费 Apple Developer ID Application 证书名称，自动启用 Hardened Runtime 正式签名（供公证零弹窗分发）
SIGN_IDENTITY="${APPLE_SIGNING_IDENTITY:--}"

SWIFTPM_CACHE="${TMPDIR:-/tmp}/macappcleaner-swiftpm-cache"
MODULE_CACHE="${TMPDIR:-/tmp}/macappcleaner-clang-module-cache"
mkdir -p "$SWIFTPM_CACHE" "$MODULE_CACHE" "$DIST_DIR"

echo "[1/4] 编译 Release 原生二进制..."
swift build -c release \
  --disable-sandbox \
  --cache-path "$SWIFTPM_CACHE/cache" \
  --config-path "$SWIFTPM_CACHE/config" \
  --security-path "$SWIFTPM_CACHE/security" \
  -Xswiftc -module-cache-path -Xswiftc "$MODULE_CACHE"

BIN_PATH="$(swift build -c release --disable-sandbox --cache-path "$SWIFTPM_CACHE/cache" --config-path "$SWIFTPM_CACHE/config" --security-path "$SWIFTPM_CACHE/security" --show-bin-path)/$APP_NAME"

echo "[2/4] 运行内置安全防线自检..."
"$BIN_PATH" --self-test

echo "[3/4] 在临时暂存区原子化组装完整 .app 包（防止 LaunchServices 缓存半成品状态）..."
STAGE_DIR="$(mktemp -d)"
STAGE_APP="$STAGE_DIR/$APP_NAME.app"
CONTENTS_DIR="$STAGE_APP/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod 755 "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

swift -module-cache-path "$MODULE_CACHE" "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "[4/4] 执行代码签名并原子替换输出产物..."
xattr -cr "$STAGE_APP" 2>/dev/null || true
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$STAGE_APP"
else
  echo "   使用 Developer ID 正式签名: $SIGN_IDENTITY"
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGE_APP"
fi

rm -rf "$FINAL_APP_BUNDLE"
mv "$STAGE_APP" "$FINAL_APP_BUNDLE"
touch "$DIST_DIR/.metadata_never_index"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$FINAL_APP_BUNDLE" 2>/dev/null || true
rm -rf "$STAGE_DIR"

echo ""
echo "✅ 打包完成：$FINAL_APP_BUNDLE"
