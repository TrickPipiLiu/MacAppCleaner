#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacAppCleaner"
DIST_DIR="$ROOT_DIR/dist"
FINAL_APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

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

echo "[4/4] 执行本地代码签名并原子替换输出产物..."
codesign --force --deep --sign - "$STAGE_APP"

rm -rf "$FINAL_APP_BUNDLE"
mv "$STAGE_APP" "$FINAL_APP_BUNDLE"
rm -rf "$STAGE_DIR"

echo ""
echo "✅ 打包完成：$FINAL_APP_BUNDLE"
