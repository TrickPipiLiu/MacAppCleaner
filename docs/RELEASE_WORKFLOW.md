# MacAppCleaner 提交与发版规范

本文档约定本仓库的日常 Git 提交规范、GitHub Actions 流水线职责划分与标准化发版步骤，确保每次发布均经过完整安全测试、产物校验且不产生重复的 macOS Runner 排队。

---

## 1. Git 提交规范（Conventional Commits）

所有提交信息使用**简体中文**，格式为：

```text
<type>(<scope>): <简明描述>
```

常用类型：
- `feat`：新增功能（如 `feat(update): 支持后台静默预下载与秒级重启更新`）
- `fix`：缺陷修复（如 `fix(update): 修复旧版在线自动更新 ZIP 结构兼容`）
- `refactor`：代码重构（不改变外部行为）
- `perf`：性能优化
- `test`：补充或调整单元测试与安全自测
- `docs`：仅文档更新（不会触发 macOS CI）
- `ci` / `build`：CI 流水线、打包脚本或构建配置变更
- `chore`：版本号升级、依赖或杂项维护（如 `chore(release): 准备发布 v1.5.2`）

---

## 2. CI / Release 流水线职责分离

仓库将持续集成与正式发版拆分为两条独立工作流，互不干扰：

| 工作流 | 触发条件 | 并发策略 | 核心职责 |
| --- | --- | --- | --- |
| `.github/workflows/ci.yml` | 推送 `main`（忽略 `docs/**`、`*.md`、`LICENSE`）或提 PR 到 `main` | 同一分支自动取消旧排队（`cancel-in-progress: true`） | 运行 `swift test`、双架构编译（`arm64` + `x86_64`）与 `codesign` 校验 |
| `.github/workflows/release.yml` | 仅推送 `v*` 标签 | 不取消（`cancel-in-progress: false`） | 校验 Tag / `Info.plist` / `RELEASE_NOTES.md` 一致性 → `swift test` → 扁平自更新 ZIP 与顶层 `.app` 断言 → DMG 卷图标与纯净 ZIP 校验 → 发布 GitHub Release 与全部 6 项资产 |

---

## 3. 标准发版 4 步流程

### 第一步：统一升级版本号与文档
使用脚本同步更新 `Resources/Info.plist` 与 `Sources/MacAppCleaner/Core/AppUpdateChecker.swift` 的版本号及构建号（构建号自动 +1）：

```bash
./scripts/release.sh --bump 1.5.2
```

随后更新：
1. `docs/RELEASE_NOTES.md`：按新版本号撰写本版发布说明（将直接作为 Git Tag 附注和 GitHub Release 正文）。
2. `README.md` / `README.en.md`：如有面向用户的新增功能或交互变更，同步更新中英文说明。

### 第二步：本地门禁预检并提交推送 `main`
```bash
./scripts/release.sh --check
git add -A
git commit -m "chore(release): 准备发布 v1.5.2"
git push origin main
```

等待 GitHub Actions 中的 **CI — Build & Safety Audit** 变绿。

### 第三步：创建附注标签并推送触发发版
```bash
./scripts/release.sh --tag
git push origin v1.5.2
```

> **为何不推荐 `git push origin main --tags` 同时推送？**
> 同时推送 `main` 和 `v*` 标签会让 `ci.yml` 与 `release.yml` 同时申请 GitHub 托管的 `macos-15` Runner，在免费配额下容易导致其中一条长时间 `queued`。先推 `main`、再推标签可完全错峰执行。

### 第四步：发版后核验
等 **Release — Universal Package & Publish** 完成后，在 GitHub Releases 页面确认：
1. 6 个资产齐全，且首个 `.zip` 为扁平自更新包 `MacAppCleaner-v<ver>.zip`（附带 `MacAppCleaner-v<ver>.zip.sha256`）。
2. 手动安装包 `MacAppCleaner.dmg`、`MacAppCleaner.zip` 及各自 `.sha256` 完整存在。
3. 在旧版应用内点击「检查更新 → 下载并重启更新」，验证可自动升级并保留权限。
