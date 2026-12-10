# 参与贡献指南（Contributing）

感谢你关注并参与 **MacAppCleaner** 的开发！为保证代码质量、系统安全底线与发布稳定性，所有开发、代码审查、提交与发版请遵循以下统一规范。

---

## 1. 开发环境与硬性约束

- **系统要求**：macOS 14.0+（Apple Silicon 或 Intel）与 Xcode / Xcode Command Line Tools。
- **零外部依赖**：仅使用 Apple 原生公开框架（`SwiftUI`、`AppKit`、`Quartz`、`Security`、`ServiceManagement`、`CryptoKit`、`UserNotifications`），不引入第三方 SwiftPM 包。
- **零编译警告**：所有改动须确保 `swift build` 与 `swift test` **零 Swift 编译器警告**。
- **不可妥协的安全底线**：
  1. 严禁对任何用户或系统文件使用 `rm -rf` 物理直删，所有清理必须移入废纸篓并记录原路径支持还原。
  2. 严禁静默强杀（`SIGKILL`）用户运行中的应用，卸载/瘦身前仅发温和退出信号。
  3. 任何新增扫描/清理路径必须接入 `SafetyGuard` 正向白名单与黑名单双重校验，严禁跟随符号链接逃逸。
  4. 任何涉及权限、清理、更新引擎或提权脚本的改动，必须同步补充单元测试或 `SelfTestRunner` 回归用例。

---

## 2. 分支与开发流程

1. **分支命名**：保持 `main` 始终处于可编译、可测试、可发布状态，日常开发建议从 `main` 切出短生命周期分支：
   - 新功能：`feat/<简短名称>`（如 `feat/space-lens-filter`）
   - 缺陷修复：`fix/<简短名称>`（如 `fix/update-zip-layout`）
   - 重构/性能：`refactor/<简短名称>`、`perf/<简短名称>`
   - 文档/CI：`docs/<简短名称>`、`ci/<简短名称>`
2. **先文档后实现（中大型改动）**：涉及架构调整、安全边界变化或交互重构时，先在 `docs/` 下更新设计方案再编码。
3. **文档与版本同步**：凡面向用户的新增功能、快捷键、交互或发版流程变更，须在同一次变更中同步更新 `README.md`、`README.en.md` 与相关 `docs/` 文档。

---

## 3. 提交信息规范（Conventional Commits）

统一使用 **Conventional Commits + 简体中文描述**：

```text
<type>(<scope>): <简明描述>
```

| Type | 适用场景 | 示例 |
| --- | --- | --- |
| `feat` | 新增功能 | `feat(update): 支持后台静默预下载与秒级重启更新` |
| `fix` | 修复缺陷 | `fix(update): 修复旧版在线自动更新 ZIP 结构兼容` |
| `refactor` | 代码重构 | `refactor(store): 拆分独立领域 Store 降低耦合` |
| `perf` | 性能优化 | `perf(menubar): 优化进程归属采样与 O(1) 路径匹配` |
| `test` | 补充/调整测试 | `test(update): 补充多 ZIP 资产 SHA-256 精确配对单测` |
| `docs` | 纯文档更新（自动跳过 macOS CI） | `docs(workflow): 补充提交、审查与发版规范文档` |
| `ci` / `build` | CI 流水线、打包或构建配置 | `ci(release): 拆分日常 CI 与标签发版流水线` |
| `chore` | 版本升级或杂项维护 | `chore(release): 准备发布 v1.5.2` |

---

## 4. 提交前本地门禁（Pre-commit Checklist）

提交代码或发起 PR 前，请逐项执行并确认通过：

```bash
# 1. 运行全量 Swift Testing 单元测试（含 83 项 Debug 安全与夹具自检）
swift test

# 2. 若修改了界面、资源、Info.plist 或打包脚本，额外验证双架构构建与 58 项 Release 自检
./scripts/build_app.sh

# 3. 逐行审查改动，确认无调试残留、无越权路径操作、无未同步文档
git diff --stat
git diff
```

---

## 5. Pull Request 与正式发版

- **PR 规范**：发起 PR 时请如实填写 `.github/pull_request_template.md`，等待 `.github/workflows/ci.yml`（**CI — Build & Safety Audit**）全部变绿后再合入 `main`。
- **正式发版与热修复**：请严格按照 [提交与发版规范（docs/RELEASE_WORKFLOW.md）](./docs/RELEASE_WORKFLOW.md) 使用 `./scripts/release.sh` 分步执行。
