#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MacAppCleaner"
DIST_DIR="$ROOT_DIR/dist"
FINAL_APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

# 可选环境变量：
# 1. 若配置了付费 Apple Developer ID Application 证书名称，自动启用 Hardened Runtime + Apple 时间戳正式签名（供公证零弹窗分发）
# 2. 若未显式配置，优先自动探测本机钥匙串中的自签名代码签名证书 "MacAppCleaner Local"（免付费开发者账号即可永久保留本机 TCC 权限）
# 3. 均不存在时回退 Ad-hoc 临时签名 "-"
DEFAULT_LOCAL_CERT="MacAppCleaner Local"
if [[ -n "${APPLE_SIGNING_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$APPLE_SIGNING_IDENTITY"
elif security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$DEFAULT_LOCAL_CERT\""; then
  SIGN_IDENTITY="$DEFAULT_LOCAL_CERT"
else
  SIGN_IDENTITY="-"
fi
UNIVERSAL_BUILD=true
PACKAGE_ZIP=false

for arg in "$@"; do
  case "$arg" in
    --native-only)
      UNIVERSAL_BUILD=false
      ;;
    --zip)
      PACKAGE_ZIP=true
      ;;
    -h|--help)
      echo "用法: ./scripts/build_app.sh [--native-only] [--zip]"
      echo "  默认构建 Apple Silicon (arm64) + Intel (x86_64) 通用双架构 Release 应用包"
      echo "  --native-only  仅编译当前本机单架构（供本地快速调试）"
      echo "  --zip          额外使用 ditto 生成保留完整代码签名的 GitHub Releases 更新包 (.zip)"
      exit 0
      ;;
    *)
      echo "❌ 未知参数: ${arg}" >&2
      exit 1
      ;;
  esac
done

SWIFTPM_CACHE="${TMPDIR:-/tmp}/macappcleaner-swiftpm-cache"
MODULE_CACHE="${TMPDIR:-/tmp}/macappcleaner-clang-module-cache"
mkdir -p "$SWIFTPM_CACHE" "$MODULE_CACHE" "$DIST_DIR"

ARCH_FLAGS=()
if [[ "$UNIVERSAL_BUILD" == "true" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
  echo "[1/4] 编译 Universal 通用双架构 (arm64 + x86_64) Release 原生二进制..."
else
  echo "[1/4] 编译本机单架构 Release 原生二进制..."
fi

swift build -c release \
  --disable-sandbox \
  ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  --cache-path "$SWIFTPM_CACHE/cache" \
  --config-path "$SWIFTPM_CACHE/config" \
  --security-path "$SWIFTPM_CACHE/security" \
  -Xswiftc -module-cache-path -Xswiftc "$MODULE_CACHE"

BIN_DIR="$(swift build -c release --disable-sandbox ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --cache-path "$SWIFTPM_CACHE/cache" --config-path "$SWIFTPM_CACHE/config" --security-path "$SWIFTPM_CACHE/security" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"

if [[ "$UNIVERSAL_BUILD" == "true" ]]; then
  FILE_DESC="$(file "$BIN_PATH")"
  if [[ "$FILE_DESC" != *"arm64"* ]] || [[ "$FILE_DESC" != *"x86_64"* ]]; then
    echo "❌ 通用二进制架构校验失败（期望同时包含 arm64 与 x86_64）：$FILE_DESC" >&2
    exit 1
  fi
  echo "   ✓ 双架构校验通过: arm64 + x86_64 Universal Binary"
fi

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
  echo "   使用 Ad-hoc 临时签名（提示：在钥匙串创建名为 \"$DEFAULT_LOCAL_CERT\" 的自签名代码签名证书后，后续更新将自动免重授隐私权限）"
  codesign --force --deep --sign - "$STAGE_APP"
elif [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]] || [[ "$SIGN_IDENTITY" == Apple\ Development:* ]] || [[ "$SIGN_IDENTITY" == Apple\ Distribution:* ]]; then
  echo "   使用 Apple 官方证书正式签名 (Hardened Runtime + Timestamp): $SIGN_IDENTITY"
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGE_APP"
else
  echo "   使用本地自签名代码签名证书签名 (本机更新永久保留隐私权限): $SIGN_IDENTITY"
  codesign --force --deep --timestamp=none --sign "$SIGN_IDENTITY" "$STAGE_APP"
fi

rm -rf "$FINAL_APP_BUNDLE"
mv "$STAGE_APP" "$FINAL_APP_BUNDLE"
touch "$DIST_DIR/.metadata_never_index"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$FINAL_APP_BUNDLE" 2>/dev/null || true
rm -rf "$STAGE_DIR"

echo ""
echo "✅ 打包完成：$FINAL_APP_BUNDLE"

if [[ "$PACKAGE_ZIP" == "true" ]]; then
  APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$FINAL_APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo 'dev')"
  ZIP_OUTPUT="$DIST_DIR/${APP_NAME}-v${APP_VERSION}.zip"
  rm -f "$ZIP_OUTPUT"
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$FINAL_APP_BUNDLE" "$ZIP_OUTPUT"
  echo "✅ 更新压缩包已生成（可直接上传至 GitHub Release 供应用内一键重启更新）：$ZIP_OUTPUT"
fi
