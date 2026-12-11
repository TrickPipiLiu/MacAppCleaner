#!/usr/bin/env bash
set -euo pipefail

# MacAppCleaner 一键终端安装 / 升级脚本（零 Gatekeeper 拦截 + 自动配置 10 年本机免重授证书）
# 用法：
#   curl -fsSL https://raw.githubusercontent.com/TrickPipiLiu/MacAppCleaner/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/TrickPipiLiu/MacAppCleaner/main/install.sh | bash -s -- --no-cert

REPO="TrickPipiLiu/MacAppCleaner"
APP_NAME="MacAppCleaner.app"
EXPECTED_BUNDLE_ID="com.trickpipiliu.MacAppCleaner"
API_URL="https://api.github.com/repos/${REPO}/releases/latest"
CERT_NAME="${MACAPPCLEANER_CERT_NAME:-MacAppCleaner Local}"
LOGIN_KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
ENABLE_LOCAL_CERT=true

for arg in "$@"; do
    case "$arg" in
        --no-cert)
            ENABLE_LOCAL_CERT=false
            ;;
        -h|--help)
            cat <<'EOF'
MacAppCleaner 一键安装脚本

用法:
  curl -fsSL https://raw.githubusercontent.com/TrickPipiLiu/MacAppCleaner/main/install.sh | bash
  curl -fsSL https://raw.githubusercontent.com/TrickPipiLiu/MacAppCleaner/main/install.sh | bash -s -- --no-cert

选项:
  --no-cert    跳过自动创建/重签本机 10 年自签名证书（保留原始安装包签名）
  -h, --help   显示此帮助信息
EOF
            exit 0
            ;;
        *)
            echo "Error: 未知参数：${arg}" >&2
            exit 1
            ;;
    esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Error: MacAppCleaner 仅支持 macOS 14.0 及以上系统。" >&2
    exit 1
fi

echo "==> 正在查询 MacAppCleaner 最新版本..."
RELEASE_JSON="$(curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: MacAppCleaner-Installer" "${API_URL}")"

read -r TAG_NAME ZIP_URL SHA_URL < <(
    python3 -c '
import json, sys
data = json.loads(sys.stdin.read())
tag = data.get("tag_name", "")
assets = data.get("assets", [])

zips = []
shas = {}
for a in assets:
    name = a.get("name", "")
    url = a.get("browser_download_url", "")
    lower = name.lower()
    if lower.endswith(".zip") and "macappcleaner" in lower:
        zips.append((name, url))
    elif lower.endswith(".zip.sha256") and "macappcleaner" in lower:
        shas[lower] = url

chosen_name, chosen_zip = "", ""
for name, url in zips:
    if "-v" in name.lower():
        chosen_name, chosen_zip = name, url
        break
if not chosen_zip and zips:
    chosen_name, chosen_zip = zips[0]

chosen_sha = shas.get(f"{chosen_name.lower()}.sha256", "") if chosen_name else ""
print(tag, chosen_zip, chosen_sha)
' <<< "${RELEASE_JSON}"
)

if [[ -z "${ZIP_URL}" || -z "${SHA_URL}" ]]; then
    echo "Error: 未在最新 Release 中找到完整的 MacAppCleaner ZIP 安装包或精确配对的 SHA-256 校验文件。" >&2
    exit 1
fi

validate_github_url() {
    local url="$1"
    if [[ "${url}" == *".."* ]] || [[ ! "${url}" =~ ^https://(github\.com/TrickPipiLiu/MacAppCleaner/releases/|objects\.githubusercontent\.com/|release-assets\.githubusercontent\.com/) ]]; then
        echo "Error: 拒绝不受信的下载链接：${url}" >&2
        exit 1
    fi
}
validate_github_url "${ZIP_URL}"
validate_github_url "${SHA_URL}"

TMP_DIR="$(mktemp -d -t macappcleaner-install)"
chmod 700 "${TMP_DIR}"
cleanup() {
    rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

ZIP_FILE="${TMP_DIR}/MacAppCleaner-${TAG_NAME}.zip"
echo "==> 正在下载 MacAppCleaner ${TAG_NAME}..."
curl -fL --progress-bar "${ZIP_URL}" -o "${ZIP_FILE}"

echo "==> 正在校验 SHA-256 完整性..."
EXPECTED_SHA="$(curl -fsSL "${SHA_URL}" | awk '{print $1}')"
if [[ ! "${EXPECTED_SHA}" =~ ^[0-9a-fA-F]{64}$ ]]; then
    echo "Error: 无效的 SHA-256 校验值，已中止安装。" >&2
    exit 1
fi
EXPECTED_SHA_LOWER="$(printf '%s' "${EXPECTED_SHA}" | tr '[:upper:]' '[:lower:]')"
ACTUAL_SHA="$(/usr/bin/shasum -a 256 "${ZIP_FILE}" | awk '{print $1}' | tr '[:upper:]' '[:lower:]')"
if [[ "${EXPECTED_SHA_LOWER}" != "${ACTUAL_SHA}" ]]; then
    echo "Error: SHA-256 校验失败（期望 ${EXPECTED_SHA_LOWER}，实际 ${ACTUAL_SHA}）。" >&2
    exit 1
fi
echo "    SHA-256 校验通过 ✓"

echo "==> 正在解压安装包..."
EXTRACT_DIR="${TMP_DIR}/extracted"
mkdir -p "${EXTRACT_DIR}"
/usr/bin/ditto -x -k "${ZIP_FILE}" "${EXTRACT_DIR}"

FOUND_APP=""
if [[ -d "${EXTRACT_DIR}/${APP_NAME}" && ! -L "${EXTRACT_DIR}/${APP_NAME}" ]]; then
    FOUND_APP="${EXTRACT_DIR}/${APP_NAME}"
else
    for sub in "${EXTRACT_DIR}"/*; do
        if [[ -d "${sub}" && ! -L "${sub}" && -d "${sub}/${APP_NAME}" && ! -L "${sub}/${APP_NAME}" ]]; then
            FOUND_APP="${sub}/${APP_NAME}"
            break
        fi
    done
fi

if [[ -z "${FOUND_APP}" || ! -d "${FOUND_APP}" ]]; then
    echo "Error: 解压包内未找到有效的 ${APP_NAME}。" >&2
    exit 1
fi

ACTUAL_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${FOUND_APP}/Contents/Info.plist" 2>/dev/null || true)"
if [[ "${ACTUAL_BUNDLE_ID}" != "${EXPECTED_BUNDLE_ID}" ]]; then
    echo "Error: 应用 Bundle Identifier 不匹配（${ACTUAL_BUNDLE_ID}），已中止安装。" >&2
    exit 1
fi

echo "==> 正在验证原始应用代码签名..."
if ! /usr/bin/codesign --verify --deep --strict "${FOUND_APP}" >/dev/null 2>&1; then
    echo "Error: 应用代码签名验证失败，已中止安装。" >&2
    exit 1
fi
echo "    原始代码签名验证通过 ✓"

has_valid_local_cert() {
    /usr/bin/security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${CERT_NAME}\""
}

ensure_local_signing_cert() {
    if has_valid_local_cert; then
        echo "==> 检测到本机已存在有效证书「${CERT_NAME}」，将直接复用以保留隐私权限 ✓"
        return 0
    fi

    echo "==> 正在为当前 Mac 生成 10 年有效（3650 天）的本机代码签名证书「${CERT_NAME}」..."
    local cert_dir="${TMP_DIR}/cert"
    mkdir -p "${cert_dir}"
    chmod 700 "${cert_dir}"

    local cnf_file="${cert_dir}/openssl.cnf"
    local key_file="${cert_dir}/cert.key"
    local crt_file="${cert_dir}/cert.crt"
    local p12_file="${cert_dir}/cert.p12"
    local p12_pass
    p12_pass="$(/usr/bin/openssl rand -hex 16)"

    cat > "${cnf_file}" <<EOF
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

    if ! /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
        -keyout "${key_file}" -out "${crt_file}" -config "${cnf_file}" >/dev/null 2>&1; then
        echo "    ⚠️ 生成本机证书失败，将平滑降级保留原包签名继续安装。" >&2
        return 1
    fi

    if ! (/usr/bin/openssl pkcs12 -export -legacy -inkey "${key_file}" -in "${crt_file}" \
        -out "${p12_file}" -passout "pass:${p12_pass}" >/dev/null 2>&1 \
        || /usr/bin/openssl pkcs12 -export -inkey "${key_file}" -in "${crt_file}" \
        -out "${p12_file}" -passout "pass:${p12_pass}" >/dev/null 2>&1); then
        echo "    ⚠️ 打包 PKCS#12 证书失败，将平滑降级保留原包签名继续安装。" >&2
        return 1
    fi

    if ! /usr/bin/security import "${p12_file}" -k "${LOGIN_KEYCHAIN}" -P "${p12_pass}" \
        -T /usr/bin/codesign -T /usr/bin/security >/dev/null 2>&1; then
        echo "    ⚠️ 导入登录钥匙串失败，将平滑降级保留原包签名继续安装。" >&2
        return 1
    fi

    echo "==> 请在弹出的系统窗口中输入开机密码或按指纹，将「${CERT_NAME}」设为代码签名信任（之后 10 年免重复授权）..."
    if ! /usr/bin/security add-trusted-cert -r trustRoot -p codeSign -k "${LOGIN_KEYCHAIN}" "${crt_file}" 2>/dev/null; then
        echo "    ⚠️ 已跳过证书信任确认，将保留原始签名继续安装（后续可随时运行 scripts/setup_local_cert.sh 补配）。" >&2
        return 1
    fi

    if has_valid_local_cert; then
        echo "    本机 10 年证书「${CERT_NAME}」已生效 ✓"
        return 0
    fi
    return 1
}

PERSISTENT_SIGNED=false
if [[ "${ENABLE_LOCAL_CERT}" == "true" ]]; then
    # 若安装包已由 Apple Developer ID 官方签名，则无需本机重签
    if /usr/bin/codesign -dvv "${FOUND_APP}" 2>&1 | grep -q "Authority=Developer ID Application:"; then
        PERSISTENT_SIGNED=true
        echo "==> 安装包已包含官方 Developer ID 签名，直接保留 ✓"
    elif ensure_local_signing_cert; then
        echo "==> 正在使用「${CERT_NAME}」对安装包签名（后续应用内在线更新将自动沿用此证书免重授）..."
        if /usr/bin/codesign --force --deep --timestamp=none --sign "${CERT_NAME}" "${FOUND_APP}" >/dev/null 2>&1 \
            && /usr/bin/codesign --verify --deep --strict "${FOUND_APP}" >/dev/null 2>&1; then
            PERSISTENT_SIGNED=true
            echo "    持久签名对齐并校验通过 ✓"
        else
            echo "    ⚠️ 本机证书重签未成功，已保留原包签名继续安装。" >&2
        fi
    fi
fi

if [[ -w "/Applications" ]]; then
    TARGET_DIR="/Applications"
else
    TARGET_DIR="${HOME}/Applications"
    mkdir -p "${TARGET_DIR}"
fi
TARGET_APP="${TARGET_DIR}/${APP_NAME}"

# 温和退出正在运行的旧版 MacAppCleaner，绝不强杀
if pgrep -x "MacAppCleaner" >/dev/null 2>&1; then
    echo "==> 正在温和关闭旧版 MacAppCleaner..."
    /usr/bin/osascript -e 'tell application "MacAppCleaner" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 1 25); do
        if ! pgrep -x "MacAppCleaner" >/dev/null 2>&1; then
            break
        fi
        sleep 0.2
    done
fi

echo "==> 正在安装到 ${TARGET_APP}..."
BACKUP_APP="${TMP_DIR}/MacAppCleaner-backup.app"
if [[ -d "${TARGET_APP}" ]]; then
    mv "${TARGET_APP}" "${BACKUP_APP}"
fi

if mv "${FOUND_APP}" "${TARGET_APP}"; then
    /usr/bin/xattr -dr com.apple.quarantine "${TARGET_APP}" 2>/dev/null || true
    echo "==> 安装完成！正在启动 MacAppCleaner ${TAG_NAME}..."
    /usr/bin/open -a "${TARGET_APP}"
    if [[ "${PERSISTENT_SIGNED}" == "true" ]]; then
        echo "✅ MacAppCleaner ${TAG_NAME} 已启动（已启用 10 年持久签名：首次在系统设置授予「完全磁盘访问权限」后，后续应用内一键更新永久免重授）。"
    else
        echo "✅ MacAppCleaner ${TAG_NAME} 已启动（零 Gatekeeper 拦截，后续可在应用内一键自动更新）。"
    fi
else
    if [[ -d "${BACKUP_APP}" ]]; then
        mv "${BACKUP_APP}" "${TARGET_APP}" || true
    fi
    echo "Error: 安装失败，已自动恢复旧版本。" >&2
    exit 1
fi
