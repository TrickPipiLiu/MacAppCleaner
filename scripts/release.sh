#!/usr/bin/env bash
set -euo pipefail

# MacAppCleaner 标准化发版辅助脚本
# 用法：
#   ./scripts/release.sh --bump <X.Y.Z> [--build <N>]   同步更新版本号与构建号
#   ./scripts/release.sh --check                        执行发版前全量门禁预检（不修改文件、不打标）
#   ./scripts/release.sh --tag                          预检通过后创建带 RELEASE_NOTES 的附注标签 vX.Y.Z

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

INFO_PLIST="Resources/Info.plist"
CHECKER_SWIFT="Sources/MacAppCleaner/Core/AppUpdateChecker.swift"
RELEASE_NOTES="docs/RELEASE_NOTES.md"
SCRATCH_DIR="/tmp/macappcleaner-build"

usage() {
  cat <<'EOF'
MacAppCleaner 标准化发版工具

用法:
  ./scripts/release.sh --bump <X.Y.Z> [--build <N>]
      同步更新 Resources/Info.plist 与 AppUpdateChecker.swift 的版本号和构建号。
      未指定 --build 时自动将当前 CFBundleVersion 加 1。

  ./scripts/release.sh --check
      执行发版前门禁检查（分支、版本号一致性、发布说明、swift test），不产生任何修改。

  ./scripts/release.sh --tag
      执行全部门禁检查（含工作区干净校验），通过后以 docs/RELEASE_NOTES.md 创建附注标签 vX.Y.Z，
      并输出标准的分步推送命令。
EOF
}

read_plist_version() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST"
}

read_plist_build() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$INFO_PLIST"
}

bump_version() {
  local new_ver="$1"
  local new_build="${2:-}"

  if [[ ! "$new_ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "❌ 版本号格式错误：$new_ver（应为语义化版本号，例如 1.5.2）" >&2
    exit 1
  fi

  local cur_ver cur_build
  cur_ver="$(read_plist_version)"
  cur_build="$(read_plist_build)"

  if [[ -z "$new_build" ]]; then
    new_build="$((cur_build + 1))"
  elif [[ ! "$new_build" =~ ^[0-9]+$ ]]; then
    echo "❌ 构建号必须为正整数：$new_build" >&2
    exit 1
  fi

  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $new_ver" "$INFO_PLIST"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $new_build" "$INFO_PLIST"

  python3 - "$CHECKER_SWIFT" "$new_ver" "$new_build" <<'PY'
import re, sys
path, new_ver, new_build = sys.argv[1], sys.argv[2], sys.argv[3]
content = open(path, 'r', encoding='utf-8').read()
updated, n1 = re.subn(
    r'(CFBundleShortVersionString[^\n]*\n[^\n]*\n\s*\.nilIfEmpty \?\? ")[^"]+(")',
    rf'\g<1>{new_ver}\g<2>',
    content,
    count=1
)
updated, n2 = re.subn(
    r'(CFBundleVersion[^\n]*\n[^\n]*\n\s*\.nilIfEmpty \?\? ")[^"]+(")',
    rf'\g<1>{new_build}\g<2>',
    updated,
    count=1
)
if n1 != 1 or n2 != 1:
    sys.stderr.write(f"❌ 未能在 {path} 精确匹配内置回退版本号（n1={n1}, n2={n2}）\n")
    sys.exit(1)
open(path, 'w', encoding='utf-8').write(updated)
PY

  echo "✓ 版本号已同步：$cur_ver ($cur_build) → $new_ver ($new_build)"
  echo "  已更新：$INFO_PLIST"
  echo "  已更新：$CHECKER_SWIFT"
  echo "  下一步：请同步更新 $RELEASE_NOTES（如有新特性请同步 README.md / README.en.md），然后提交并运行 ./scripts/release.sh --check"
}

run_preflight() {
  local require_clean="$1"
  local ver build tag branch

  ver="$(read_plist_version)"
  build="$(read_plist_build)"
  tag="v${ver}"
  branch="$(git rev-parse --abbrev-ref HEAD)"

  echo "=== MacAppCleaner 发版前门禁检查 (${tag}, Build ${build}) ==="

  if [[ "$branch" != "main" ]]; then
    echo "❌ 当前分支为 '${branch}'，请在 'main' 分支执行发版。" >&2
    exit 1
  fi
  echo "✓ 当前分支：main"

  if [[ "$require_clean" == "true" ]]; then
    if [[ -n "$(git status --porcelain)" ]]; then
      echo "❌ 工作区存在未提交改动，请先完成提交再创建发布标签。" >&2
      git status --short >&2
      exit 1
    fi
    echo "✓ 工作区干净"
  fi

  # 校验 AppUpdateChecker.swift 内置回退版本与 Info.plist 一致
  python3 - "$CHECKER_SWIFT" "$ver" "$build" <<'PY'
import re, sys
path, ver, build = sys.argv[1], sys.argv[2], sys.argv[3]
content = open(path, 'r', encoding='utf-8').read()
m1 = re.search(r'CFBundleShortVersionString[^\n]*\n[^\n]*\n\s*\.nilIfEmpty \?\? "([^"]+)"', content)
m2 = re.search(r'CFBundleVersion[^\n]*\n[^\n]*\n\s*\.nilIfEmpty \?\? "([^"]+)"', content)
if not m1 or m1.group(1) != ver:
    sys.stderr.write(f"❌ {path} 回退版本号 ({m1.group(1) if m1 else 'N/A'}) 与 Info.plist ({ver}) 不一致！\n")
    sys.exit(1)
if not m2 or m2.group(1) != build:
    sys.stderr.write(f"❌ {path} 回退构建号 ({m2.group(1) if m2 else 'N/A'}) 与 Info.plist ({build}) 不一致！\n")
    sys.exit(1)
PY
  echo "✓ Info.plist 与 AppUpdateChecker.swift 版本/构建号一致：${ver} (${build})"

  if [[ ! -f "$RELEASE_NOTES" ]] || ! grep -q "${tag}" "$RELEASE_NOTES"; then
    echo "❌ ${RELEASE_NOTES} 缺失或未包含版本号 ${tag}！" >&2
    exit 1
  fi
  echo "✓ ${RELEASE_NOTES} 已包含 ${tag} 发布说明"

  echo "→ 正在运行单元测试与全量安全自测..."
  swift test --disable-sandbox --scratch-path "$SCRATCH_DIR"
  echo "✓ 所有单元测试与安全自测通过"
}

create_tag() {
  run_preflight "true"

  local ver tag
  ver="$(read_plist_version)"
  tag="v${ver}"

  if git rev-parse -q --verify "refs/tags/${tag}" >/dev/null; then
    echo "❌ 标签 ${tag} 已存在，请勿重复打标。如需发新版本请先运行 ./scripts/release.sh --bump <X.Y.Z>" >&2
    exit 1
  fi

  git tag -a "$tag" -F "$RELEASE_NOTES"
  echo ""
  echo "✓ 已创建附注标签：${tag}（说明取自 ${RELEASE_NOTES}）"
  echo ""
  echo "请按以下分步顺序推送（避免 main CI 与 Release CI 同时争抢 macOS Runner）："
  echo "  1. 先推送主分支：git push origin main"
  echo "  2. 确认 main CI 通过后，再推送发布标签：git push origin ${tag}"
}

case "${1:-}" in
  --bump)
    [[ $# -ge 2 ]] || { usage; exit 1; }
    new_ver="$2"
    new_build=""
    if [[ "${3:-}" == "--build" ]]; then
      new_build="${4:-}"
    fi
    bump_version "$new_ver" "$new_build"
    ;;
  --check)
    run_preflight "false"
    ;;
  --tag)
    create_tag
    ;;
  -h|--help|"")
    usage
    ;;
  *)
    echo "❌ 未知参数：$1" >&2
    usage
    exit 1
    ;;
esac
