#!/usr/bin/env bash
set -euo pipefail

# MacAppCleaner 本机 10 年自签名代码签名证书一键配置工具
# 用途：在当前 Mac 的「登录」钥匙串中创建并信任名为 "MacAppCleaner Local" 的代码签名证书，
#      并授予 /usr/bin/codesign 访问权限，使后续本地构建或应用内在线自动更新永久保留
#      「完全磁盘访问」等 macOS 隐私权限（仅作用于当前 Mac，零费用、10 年有效）。
#
# 用法：
#   ./scripts/setup_local_cert.sh                   # 创建并信任证书
#   ./scripts/setup_local_cert.sh --resign-app      # 创建/验证证书并重签 /Applications/MacAppCleaner.app

CERT_NAME="${MACAPPCLEANER_CERT_NAME:-MacAppCleaner Local}"
LOGIN_KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
RESIGN_APP=false
TARGET_APP="/Applications/MacAppCleaner.app"

for arg in "$@"; do
  case "$arg" in
    --resign-app) RESIGN_APP=true ;;
    -h|--help)
      echo "用法: $0 [--resign-app]"
      exit 0
      ;;
    *)
      echo "❌ 未知参数: $arg" >&2
      exit 1
      ;;
  esac
done

has_valid_cert() {
  security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${CERT_NAME}\""
}

if has_valid_cert; then
  echo "✓ 本机已存在有效的代码签名证书：${CERT_NAME}"
else
  TMP_DIR="$(mktemp -d)"
  chmod 700 "$TMP_DIR"
  trap 'rm -rf "$TMP_DIR"' EXIT

  CNF_FILE="${TMP_DIR}/openssl.cnf"
  KEY_FILE="${TMP_DIR}/cert.key"
  CRT_FILE="${TMP_DIR}/cert.crt"
  P12_FILE="${TMP_DIR}/cert.p12"
  P12_PASS="$(openssl rand -hex 16)"

  cat > "$CNF_FILE" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = codesign_ext
prompt             = no

[ req_dn ]
CN = ${CERT_NAME}

[ codesign_ext ]
basicConstraints = critical, CA:FALSE
keyUsage         = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

  echo "==> 正在生成 10 年期（3650 天）本机代码签名证书「${CERT_NAME}」..."
  openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -keyout "$KEY_FILE" -out "$CRT_FILE" -config "$CNF_FILE" >/dev/null 2>&1

  openssl pkcs12 -export -legacy -inkey "$KEY_FILE" -in "$CRT_FILE" \
    -out "$P12_FILE" -passout "pass:${P12_PASS}" >/dev/null 2>&1 \
    || openssl pkcs12 -export -inkey "$KEY_FILE" -in "$CRT_FILE" \
      -out "$P12_FILE" -passout "pass:${P12_PASS}" >/dev/null 2>&1

  echo "==> 正在导入登录钥匙串并授予 /usr/bin/codesign 静默签名权限..."
  security import "$P12_FILE" -k "$LOGIN_KEYCHAIN" -P "$P12_PASS" \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null

  echo "==> 正在将该证书设为「代码签名始终信任」（请在弹出的系统窗口中输入密码或按指纹确认）..."
  security add-trusted-cert -r trustRoot -p codeSign -k "$LOGIN_KEYCHAIN" "$CRT_FILE"

  if has_valid_cert; then
    echo "✓ 证书「${CERT_NAME}」已创建并生效！"
  else
    echo "⚠️ 证书已导入，但尚未被系统识别为有效代码签名证书。请在「钥匙串访问」中将「${CERT_NAME}」的「代码签名」设为「始终信任」。" >&2
    exit 1
  fi
fi

if [[ "$RESIGN_APP" == "true" ]]; then
  if [[ ! -d "$TARGET_APP" ]]; then
    echo "⚠️ 未找到 ${TARGET_APP}，跳过重签。"
    exit 0
  fi

  if pgrep -x "MacAppCleaner" >/dev/null 2>&1; then
    echo "==> 正在温和退出运行中的 MacAppCleaner..."
    osascript -e 'tell application "MacAppCleaner" to quit' 2>/dev/null || true
    for _ in $(seq 1 25); do
      pgrep -x "MacAppCleaner" >/dev/null 2>&1 || break
      sleep 0.2
    done
  fi

  echo "==> 正在使用「${CERT_NAME}」重签 ${TARGET_APP}..."
  codesign --force --deep --timestamp=none --sign "${CERT_NAME}" "${TARGET_APP}"
  codesign --verify --deep --strict "${TARGET_APP}"
  echo "✓ 重签并校验通过："
  codesign -dvv "${TARGET_APP}" 2>&1 | grep -E "Authority=|Identifier=" || true

  open "${TARGET_APP}"
  echo "✅ MacAppCleaner 已重新启动。请前往「系统设置 → 隐私与安全性 → 完全磁盘访问权限」重新勾选一次，后续更新即可永久免重授！"
fi
