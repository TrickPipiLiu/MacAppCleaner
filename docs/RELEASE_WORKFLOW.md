# MacAppCleaner 全链路开发、提交与发版规范

本文档定义本仓库从日常开发、本地自检、代码提交、持续集成（CI）到正式发版、紧急热修复（Hotfix）与异常回滚的完整标准流程，确保每次交付均通过全量安全回归且不产生重复的 macOS Runner 排队。

---

## 1. 日常开发与提交规范

详细编码约束、分支命名与 PR 检查清单见 [CONTRIBUTING.md](../CONTRIBUTING.md)。

### Conventional Commits（简体中文）
```text
<type>(<scope>): <简明描述>
```
- `feat`：新增功能（如 `feat(update): 支持后台静默预下载与秒级重启更新`）
- `fix`：缺陷修复（如 `fix(update): 修复旧版在线自动更新 ZIP 结构兼容`）
- `refactor` / `perf`：重构或性能优化
- `test`：补充或调整单元测试与安全自测
- `docs`：纯文档更新（`ci.yml` 通过 `paths-ignore` 自动跳过，不消耗 macOS Runner）
- `ci` / `build`：CI 流水线、打包脚本或构建配置变更
- `chore`：版本号升级或杂项维护（如 `chore(release): 准备发布 v1.5.2`）

---

## 2. CI / Release 流水线职责分离

仓库将持续集成与正式发版拆分为两条独立工作流，互不干扰：

| 工作流 | 触发条件 | 并发策略 | 核心职责 |
| --- | --- | --- | --- |
| `.github/workflows/ci.yml` | 推送 `main`（忽略 `docs/**`、`*.md`、`LICENSE`）或提 PR 到 `main` | 同分支自动取消旧排队（`cancel-in-progress: true`） | 运行 `swift test`、双架构编译（`arm64` + `x86_64`）与 `codesign` 校验 |
| `.github/workflows/release.yml` | 仅推送 `v*` 标签 | 不取消（`cancel-in-progress: false`） | 校验 Tag / `Info.plist` / `RELEASE_NOTES.md` 一致性 → `swift test` → 扁平自更新 ZIP 与顶层 `.app` 断言 → DMG 卷图标与纯净 ZIP 校验 → 发布 GitHub Release 与全部 6 项资产 |

---

## 3. 标准发版 4 步流程

### 第一步：统一升级版本号并同步文档
使用发版脚本同步更新 `Resources/Info.plist` 与 `Sources/MacAppCleaner/Core/AppUpdateChecker.swift` 的版本号及构建号（构建号自动 +1）：

```bash
./scripts/release.sh --bump 1.5.2
```

随后按需更新以下文档：
1. `docs/RELEASE_NOTES.md`：**必更**，按新版本号撰写本版更新亮点与安装说明（将直接作为 Git Tag 附注和 GitHub Release 正文）。
2. `README.md` 与 `README.en.md`：更新顶部发布说明版本号链接；若有面向用户的新特性、快捷键或架构改动，同步更新中英文说明。

### 第二步：本地门禁预检并推送 `main`
```bash
./scripts/release.sh --check
git add -A
git commit -m "chore(release): 准备发布 v1.5.2"
git push origin main
```

等待 GitHub Actions 中的 **CI — Build & Safety Audit** 变绿。

### 第三步：创建附注标签并单独推送触发发版
```bash
./scripts/release.sh --tag
git push origin v1.5.2
```

> **为何不推荐 `git push origin main --tags` 同时推送？**
> 同时推送 `main` 和 `v*` 标签会让 `ci.yml` 与 `release.yml` 同时申请 GitHub 托管的 `macos-15` Runner，在免费配额下容易导致其中一条长时间 `queued`。先推 `main`、待 CI 通过后再推标签可完全错峰执行。

### 第四步：发版后端到端核验
等 **Release — Universal Package & Publish** 完成后，核验以下 3 项：
1. GitHub Releases 页面 6 个资产齐全，且首个 `.zip` 为扁平自更新包 `MacAppCleaner-v<ver>.zip`（附带 `MacAppCleaner-v<ver>.zip.sha256`）。
2. 手动安装包 `MacAppCleaner.dmg`、`MacAppCleaner.zip` 及各自 `.sha256` 完整存在且 SHA-256 匹配。
3. 在上一版本已安装应用内点击 **「检查更新 → 下载并重启更新」**，验证自动下载、校验、替换重启及隐私权限保留正常。

---

## 4. 紧急热修复（Hotfix）与发布异常回滚

### 紧急热修复（如线上自动更新或崩溃问题）
1. 在 `main`（或基于当前最新 Tag 切出的 `fix/<问题名>` 分支）最小化修复缺陷并补充回归单测。
2. 递增 Patch 版本号（如 `1.5.1` → `1.5.2`）：`./scripts/release.sh --bump 1.5.2`。
3. 更新 `docs/RELEASE_NOTES.md` 说明修复内容，走完上述第 2–4 步正式发布新版本。
4. **严禁覆盖或删除已对外发布的旧 Tag**（避免已下载用户的 SHA-256 与缓存产生冲突），一律通过递增 Patch 版本向前修复。

### 发布异常回滚
- 若新发布版本在核验阶段发现严重问题：立即在 GitHub Releases 页面将该 Release 标记为 **Pre-release** 或删除该 Release（使 `/releases/latest` 自动回落至上一个稳定版本），待热修复版本验证通过后再正式发布。
