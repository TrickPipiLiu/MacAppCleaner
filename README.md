# MacAppCleaner

[![CI — Build & Safety Audit](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml)
[![Release — Universal Package & Publish](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/release.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014.0%2B-blue)
![Swift](https://img.shields.io/badge/swift-5.10-orange)

**原生 Swift 打造的 macOS 一键安全体检、应用连根卸载、空间透视雷达、架构瘦身与开发者全栈清理工具**

[简体中文](./README.md) · [English](./README.en.md) · [发布说明 (v1.5.1)](./docs/RELEASE_NOTES.md) · [提交与发版规范](./docs/RELEASE_WORKFLOW.md) · [贡献指南](./CONTRIBUTING.md) · [MIT License](./LICENSE)

- **运行平台**：macOS 14.0+（Universal 双架构：Apple Silicon `arm64` + Intel `x86_64`）
- **技术架构**：纯 Apple 公开原生框架（`SwiftUI` + `AppKit` + `Quartz` + `Security` + `ServiceManagement` + `CryptoKit` + `UserNotifications`），零第三方依赖、零 `xcselect` 命令行工具弹窗依赖
- **隐私与安全**：面向小白全方位防误伤设计、零遥测零追踪、所有扫描与清理 100% 本地离线完成（仅应用内更新按需访问 GitHub Releases 官方白名单接口）、零静默强杀进程、零 `rm -rf` 物理直删、支持悬浮 Toast 与审计日志 **「一键撤销 / 放回原处」**；扫描全程启用 Darwin `IOPOL_THROTTLE` 磁盘礼让与有界并发

![MacAppCleaner 一键安全体检首页](docs/screenshots/smart-care.png)

## 目录

- [界面预览](#界面预览)
- [小白 30 秒安装指南（必看）](#小白-30-秒安装指南必看)
- [核心特性](#核心特性)
- [快捷键速查](#快捷键速查)
- [安全设计](#安全设计)
- [命令行自检与单元测试](#命令行自检与单元测试)
- [从源码编译与打包](#从源码编译与打包)
- [项目目录结构](#项目目录结构)
- [常见问题](#常见问题)
- [参与贡献](#参与贡献)
- [开源协议](#开源协议)

## 界面预览

| 应用连根卸载（来源标记 + 防丢数据） | 磁盘空间透视雷达（占比圆环 + 目录解读） |
| :---: | :---: |
| ![应用连根卸载](docs/screenshots/uninstaller.png) | ![磁盘空间透视雷达](docs/screenshots/space-lens.png) |
| **应用架构无损瘦身（原生剥离 + 原版备份）** | **日常系统与应用垃圾清理（零退登）** |
| ![应用架构无损瘦身](docs/screenshots/universal-thinning.png) | ![日常系统与应用垃圾清理](docs/screenshots/system-junk.png) |
| **macOS 实用急救工具箱（快照释放 + 六大修复）** | **双向安全边界自检中心（83 项全量回归）** |
| ![macOS 实用急救工具箱](docs/screenshots/system-toolbox.png) | ![双向安全边界自检中心](docs/screenshots/safety-audit.png) |

<details>
<summary>展开查看：孤儿残留深度扫描界面</summary>

![孤儿残留深度扫描](docs/screenshots/orphan-cleaner.png)

</details>

## 小白 30 秒安装指南（必看）

### 方式一：终端一行命令安装（强烈推荐 · 零拦截 + 10 年自动更新免重授权限）

打开「终端」粘贴下面一行回车，脚本会自动下载最新正式版、校验 SHA-256、清除隔离属性避免系统拦截，并自动为当前 Mac 创建并信任 10 年期本机自签名证书 `MacAppCleaner Local`（后续每次应用内一键更新永久保留「完全磁盘访问权限」，无需重复授权）：

```bash
curl -fsSL https://raw.githubusercontent.com/TrickPipiLiu/MacAppCleaner/main/install.sh | bash
```

> 如不想在钥匙串创建本机证书，可在末尾追加 `-s -- --no-cert`（仍享零拦截安装与自动更新）。

### 方式二：图形界面拖拽安装（纯鼠标 3 步）

由于本项目是免费开源软件（未向苹果缴纳每年 \$99 的商业开发者证书年费），从浏览器下载后**第一次打开**可能会弹出系统安全提示框（“未打开 / Apple 无法验证”）。无需敲任何复杂命令，按下面 **3 步纯鼠标点按**即可（仅首次需要，之后永久正常秒开）：

1. **下载并拖入应用程序**：前往 [Releases 下载页](https://github.com/TrickPipiLiu/MacAppCleaner/releases) 优先下载 **`MacAppCleaner.zip`**（双击即可直接解压出文件夹，系统不会拦截压缩包本身；也可下载 `MacAppCleaner.dmg`），把里面的 **`MacAppCleaner`** 图标拖进右侧 **`Applications`（应用程序）** 文件夹，然后去「应用程序」或启动台双击它。
2. **弹窗点「完成」（别点蓝色按钮！）**：看到“未打开 MacAppCleaner”弹窗时，**✅ 点击左边的灰色「完成」按钮**（**❌ 千万不要点右边蓝色的「移到废纸篓」**！安装包内同时附带了免拦截的《首次打不开请点我（图文指南）.pdf》可随时对照查看）。
3. **在系统设置点一次「仍要打开」**：点击屏幕左上角 ** 苹果图标 →「系统设置」→ 左侧「隐私与安全性」**，往下拉到最底部，找到“已阻止使用 MacAppCleaner”，点击右侧的 **「仍要打开」** 并输入开机密码或按指纹，就大功告成了！

> **懒人一键快捷法（可选）**：如果你懒得去系统设置里往下滑，把软件拖进 `Applications` 后，按键盘 `⌘ + 空格` 搜 **「终端」** 打开，粘贴下面这一行按回车，即可一键解除限制并自动打开软件：
> ```bash
> xattr -cr /Applications/MacAppCleaner.app && open /Applications/MacAppCleaner.app
> ```

首次进入软件后，建议点击底部提示条开启 **「完全磁盘访问权限」**，这样才能完整扫描并清理微信/办公软件等 `~/Library/Containers` 沙盒内部缓存残留。

## 核心特性

### 1. 一键安全体检（Smart Care · 零风险首页总览）
- 打开软件一键有界并发扫描全盘 5 大纯安全缓存域（日常应用与沙盒纯缓存、崩溃诊断日志、包管理离线缓存、AI 编辑器冗余旧版插件、已卸载软件无主纯缓存），支持随时 **「停止扫描」** 协作中止，**100% 物理隔离聊天记录、账号密码、个人文稿与下载安装包**，小白闭眼点也不会删错任何数据。

### 2. 应用连根卸载（支持拖放 `.app` 卸载、一键重置保数据与键盘导航）
- **随处拖放卸载、原生右键与键盘 `↑/↓` 导航**：支持将 `/Applications`、`~/Downloads` 或桌面上的任意第三方 `.app` 直接拖入窗口或程序坞（Dock）图标即刻穿透分析残留；自动标注 **「App Store」** 与 **「外部安装」** 来源标签，列表支持原生右键菜单与 `↑/↓` 键盘快速切换。
- **防丢未保存文档与「一键重置配置与缓存」**：卸载运行中应用时仅发送温和退出信号，绝不静默强杀；针对微信、飞书、钉钉、Navicat、Obsidian 等高敏本地数据软件内置显著提醒，提供 **「一键重置」** 与 **「重装修复保数据」** 策略（严禁勾选 `.app` 本体，自动保护 `Application Support` / `Containers` 用户数据）。

### 3. 纯原生通用二进制架构无损瘦身（Universal Binary Thinning）
- 纯 Swift 原生解析 Mach-O Fat Header（零依赖 `/usr/bin/lipo`，未装 Xcode 开发工具的小白电脑开箱即用），安全剥离非本机芯片指令集切片；自动跳过 `_CodeSignature/CodeResources` 原始字节封签文件、App Store 签名应用及未安全退出的运行中应用，保留原属主并强制通过 APFS 零拷贝在废纸篓留存原版备份，随时支持一键原子回滚。

### 4. 磁盘空间透视雷达 + 大文件与 SHA-256 精确去重（含 QuickLook 预览）
- **交互式圆环空间透视（Space Lens）**：基于内核级单遍 `fts_open` 极速测算层级占比并自动剔除 iCloud 云端虚高占位（`SF_DATALESS`）；未开启完全磁盘访问权限时提供 **免授权零弹窗模式**（自动跳过 19 处 TCC 隐私目录），配备中文目录解读、个人文件夹防整删安全锁、原生 QuickLook 快速预览与右键菜单。
- **大文件与流式 SHA-256 去重**：自动跳过未下载的 iCloud 云端占位文件、`.utm`/`.pvm` 虚拟机与 `.photoslibrary`/`.git` 包结构，拦截 `.kdbx`/`.keychain-db` 密码保险箱，禁止对 `.sqlite`/`.db` 数据库默认自动勾选副本；支持 QuickLook 一键预览、协作取消扫描，且每组重复文件强制保留至少 1 份原件。

### 5. 开发者全栈缓存、AI 编辑器插件去重与本地大模型巡检（四合一工作台）
- **全局工具缓存与闲置工程瘦身**：智能锁定 `JetBrains Rider / IntelliJ / PyCharm` 当前最高版本配置，清理旧版缓存及 `SwiftPM`、`CocoaPods`、`Homebrew`、`npm`、`NuGet` 缓存；支持按 30 天闲置阈值清理 `node_modules`、`.NET bin/obj`、`Swift .build` 等构建产物。
- **AI 编辑器与本地大模型巡检**：精准去重 `Cursor`、`VS Code`、`Windsurf`、`Trae` 升级后堆积的旧版本插件（锁定最新版与 `mcp.json`）；支持 `Ollama`（跨模型共享 `sha256-*` 权重块引用计数防误删 + 中断碎片识别）、`HuggingFace Hub` 与 `LM Studio` 模型空间管理。

### 6. 实用急救工具箱 + Time Machine 本地隐形快照释放
- 一键巡检并安全释放 macOS 启动盘上的 `com.apple.TimeMachine.*.local` 临时快照（治好“删了几十 GB 文件但可用空间不涨”的痛点，不影响外接备份盘）；内置 **刷新 DNS 缓存**、**修复右键「打开方式」重复与幽灵图标**、**重置访达缩略图缓存**、**清理用户字体乱码缓存**、**温和重启 Finder/Dock** 与 **清空敏感剪贴板** 六大零删文件急救工具。

### 7. 同源品牌菜单栏三合一速控中心（磁盘 + 内存压力 + CPU 负载）
- 菜单栏采用与主应用图标高度一致的 **18×18pt 同源矢量模板盾牌图标**，可按需组合显示 **APFS 可用容量**（含 6 小时防骚扰低空间预警）、**物理内存占用 %** 与 **Darwin CPU 实时负载 %**，设置页内置所见即所得状态栏预览胶囊与丝滑自适应窗口高度动画。
- 弹窗内支持 **内存 / CPU 双览切换** 与 **压力感知自动折叠**（正常负载一行收起，高负载自动展开），自动聚合多进程前台应用（如 Chrome / Cursor 及其全部 Helper 子进程）真实物理内存与 CPU 足迹，所有退出与缓存释放操作均采用显式二次确认（仅发温和退出信号、绝不强杀）。

### 8. 纯原生自动检查更新 + 后台预下载秒级重启 + 同证书免重授权限
- **零第三方依赖秒级更新**：启动后 8 秒自动检查、每 2 小时静默巡检 GitHub Releases（持久化冷却窗口防重复请求）；发现新版本后后台静默预下载并暂存，主窗口顶部内联状态条与菜单栏同步呈现下载/校验/就绪状态，点击 **「立即重启更新」** 在 1 秒内完成原子替换与重启（支持「跳过此版本」、清理任务互斥保护及 `/Volumes/` 只读 DMG 挂载降级引导）。
- **Fail-Closed 多层安全校验与免重授隐私权限**：精确锁定 GitHub Releases 与官方资产直链白名单 + 强制 `.zip` / `.zip.sha256` 双资产配对 + `CryptoKit` 256KB 流式 **SHA-256** 校验 + `0o700` 原子替换脚本 + 替换前二次 `codesign` 与严格 `TeamIdentifier` 复核；若使用本机自签名证书（如 `MacAppCleaner Local`）或 `Apple Development` / `Developer ID` 证书签名，应用内重启更新会自动对齐身份并**永久保留 macOS 隐私权限**，无需每次更新后重新授权。

### 9. 渐进式披露双模式 + 悬浮一键撤销 Toast + 全量安全回归自检
- 侧边栏底部支持 **「标准模式」** 与 **「极客与开发模式」** 一键切换，13 大功能收敛为 **7 组手风琴侧边栏**；清理完成后悬浮状态 Toast 支持 **「一键撤销」** 闭环（悬停暂停自动消失），配合永久忽略白名单与审计日志原位还原。
- 内置 **83 项 Debug 全量安全与动态夹具自检 + 58 项 Release 离线自检 + 26 项 Swift Testing 单元测试**。

## 快捷键速查

| 快捷键 | 功能说明 |
| --- | --- |
| `⌘R` | 刷新 / 重新扫描当前所在功能模块 |
| `⌘F` | 聚焦当前页面搜索输入框 |
| `⌘O` | 打开文件面板选择外部 `.app` 执行连根卸载分析 |
| `⌘1` ~ `⌘8` | 快速切换左侧八大空间深度清理核心模块 |
| `⌘T` | 打开「实用急救工具箱」（释放本地快照与系统修复） |
| `⌘9` / `⌘0` | 打开「安全边界与忽略白名单」/「清理审计日志」 |
| `↑` / `↓` | 在「应用连根卸载」列表中快速切换相邻应用 |
| `Esc` 或 `⌘[` | 在「磁盘空间透视」子目录中快速返回上一级目录 |

## 安全设计

1. **100% 废纸篓可逆机制与一键原位恢复**：全项目零 `rm -rf` 物理抹除调用。所有清理项均移入系统废纸篓并记录完整原路径，支持悬浮 Toast「一键撤销」或在「清理审计日志」放回原处；还原目标严格校验白名单与软链逃逸，提权载荷采用 Base64 封装阻断注入。
2. **双向白名单 + 黑名单双层铁闸（`SafetyGuard`）**：任何待清理路径必须同时满足「命中受控清理目录正向白名单」且「未触碰 SIP 系统区、个人文稿 `~/Documents`、桌面文档、密码保险箱、钥匙串、SSH 密钥、iCloud 云盘、容器虚拟磁盘及 AI 密钥黑名单」。
3. **绝不静默强杀与反干扰磁盘礼让**：卸载/瘦身前仅发送温和退出信号保护未保存文档；所有重型扫描默认开启 Darwin `IOPOL_THROTTLE` 磁盘礼让与有界并发，后台静默驻留零定时遍历废纸篓。
4. **隐私透明**：零统计 SDK、零遥测、零崩溃上报；所有磁盘扫描与清理 100% 本地离线完成，唯一联网行为为可随时关闭的 GitHub Releases 更新检查与官方白名单安装包下载（强制 HTTPS + SHA-256 + 代码签名校验）。

## 命令行自检与单元测试

无需打开界面即可运行完整安全边界自检与 Swift Testing 单元测试：

```bash
# 运行全部 26 项 Swift Testing 单元测试（含 83 项 Debug 全量安全自检）
swift test

# 运行 Release 产物自带的 58 项离线安全边界自检
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

## 从源码编译与打包

环境要求：**macOS 14.0+**，已安装 Xcode 或 **Xcode Command Line Tools**（`xcode-select --install`）。

```bash
# 1. 编译 Release 双架构通用版、执行安全自检并自动探测稳定签名证书，生成 dist/MacAppCleaner.app
./scripts/build_app.sh

# 1b. 若需同时产出供应用内自更新使用的 .zip 与 .zip.sha256：
./scripts/build_app.sh --zip

# 2. 一键生成带小白图文指南 PDF 的 dist/MacAppCleaner.dmg 与免拦解压版 dist/MacAppCleaner.zip（含 .sha256）
./scripts/build_dmg.sh --skip-build --open
```

> **多级稳定证书自动探测（更新免重授隐私权限）**：`build_app.sh` 按 `APPLE_SIGNING_IDENTITY` 环境变量 → `Developer ID Application:` → `Apple Development:`（免费 Apple ID 登录 Xcode 即可签发）→ 本机自签名 `"MacAppCleaner Local"` → Ad-hoc `-` 自动选择签名证书。命中任意稳定证书后，后续构建或应用内重启更新均永久保留「完全磁盘访问」等系统权限。

### GitHub Actions 标准化发版

仓库已将日常持续集成（`.github/workflows/ci.yml`）与标签发版（`.github/workflows/release.yml`）拆分为独立流水线，并通过 `scripts/release.sh` 提供统一发版门禁。完整流程见 [提交与发版规范](./docs/RELEASE_WORKFLOW.md)：

```bash
# 1. 同步更新版本号与构建号，并更新 docs/RELEASE_NOTES.md（及中英文 README）
./scripts/release.sh --bump 1.5.2

# 2. 本地门禁预检通过后提交并先推送 main（等待 ci.yml 变绿）
./scripts/release.sh --check
git add -A && git commit -m "chore(release): 准备发布 v1.5.2"
git push origin main

# 3. 创建带发布说明的附注标签并单独推送，触发 release.yml 自动打包发布全部 6 项资产
./scripts/release.sh --tag
git push origin v1.5.2
```

## 项目目录结构

```text
MacAppCleaner/
├── install.sh                     # 一键终端安装脚本（零拦截 + SHA-256 校验 + 自动配置 10 年本机免重授证书）
├── Package.swift                  # SwiftPM 包定义（零外部依赖，纯系统原生框架）
├── CONTRIBUTING.md                # 开发规范、安全底线、Conventional Commits 与 PR 检查指南
├── docs/
│   ├── RELEASE_NOTES.md           # GitHub Releases 新版本说明与小白安装指南
│   ├── RELEASE_WORKFLOW.md        # 全链路开发、提交、CI/Release 分离与热修复/回滚规范
│   └── screenshots/               # README 界面预览截图（不打入 .app 包体）
├── Resources/
│   └── Info.plist                 # 应用元数据、版本号与 Dock 拖放 .app 声明
├── Sources/MacAppCleaner/
│   ├── MacAppCleanerApp.swift     # 应用生命周期、84pt 窗口事件引擎、菜单栏与全局快捷键
│   ├── Core/                      # 安全守卫、POSIX fts、I/O 礼让、进程归属、Updater 自动更新子模块与自检套件
│   ├── Models/                    # 数据模型与多维排序规则
│   ├── ViewModels/                # 主协调器 AppViewModel 与独立领域 Store
│   └── Views/                     # Nordic Slate & Royal Indigo 设计系统、内联更新条、双模式侧边栏、菜单栏与各清理视图
├── Tests/MacAppCleanerTests/      # Swift Testing 自动化单元测试套件（26 项）
├── scripts/
│   ├── generate_icon.swift        # 基于 CoreGraphics / ImageIO 动态绘制生成 AppIcon.icns
│   ├── generate_dmg_assets.swift  # 动态绘制 DMG Retina 引导背景与矢量《首次打不开请点我.pdf》
│   ├── build_app.sh               # Release 双架构编译 + 多级证书探测 + 安全自检 + --zip/.sha256
│   ├── build_dmg.sh               # 一键生成带图文指南的 .dmg 镜像与免拦解压版 .zip
│   ├── release.sh                 # 标准化发版辅助脚本（--bump / --check / --tag）
│   └── setup_local_cert.sh        # 一键配置本机 10 年自签名证书并重签应用（更新免重授权限）
└── .github/
    ├── workflows/ci.yml           # 日常 main/PR 持续集成（swift test + 双架构编译 + 并发去重）
    ├── workflows/release.yml      # 独立 v* 标签发版流水线（一致性校验 + 6 项资产构建与发布）
    ├── pull_request_template.md   # 标准化 PR 变更与验证检查模板
    └── ISSUE_TEMPLATE/            # 标准化 Bug 反馈与功能建议模板
```

## 常见问题

**Q：下载后双击提示「未打开 MacAppCleaner / Apple 无法验证」怎么办？**
**千万别点蓝色的「移到废纸篓」！** 点击左边的 **「完成」**，然后打开 **「系统设置 → 隐私与安全性」** 往下拉到底部，点击 **「仍要打开」** 验证开机密码即可（仅首次需要，之后永久正常打开）。安装包内也附带了图文对照版《首次打不开请点我（图文指南）.pdf》。

**Q：为什么某些应用的残留扫不出来？**
`~/Library/Containers`、`Group Containers` 等目录受 TCC 保护，需授予「完全磁盘访问权限」；授权后重新扫描即可。

**Q：如何做到后续更新免重复授予隐私权限？**
个人长期使用可直接通过顶部的一行终端安装命令（`install.sh`），或在已安装后运行 `./scripts/setup_local_cert.sh --resign-app`（在当前 Mac 钥匙串生成 10 年有效的 `MacAppCleaner Local` 自签名代码签名证书并重签已安装应用）。完成一次「完全磁盘访问」授权后，后续无论是本地重装还是应用内从 GitHub 一键重启更新，更新器都会自动用同一张本机证书对齐签名，永久保留系统权限（仅对配置了证书的本机生效）。

**Q：清理后后悔了怎么还原？**
所有被清理项都安全移入系统废纸篓。你可以直接在清理完成的悬浮提示条点击 **「一键撤销」**，或打开左侧 **「清理审计日志」** 点击任意单条/整批记录右侧的 **「放回原处」**。

**Q：应用会上传我的隐私数据吗？**
绝对不会。零统计 SDK、零遥测、零崩溃上报；所有扫描与清理 100% 在本地离线完成。仅在开启「自动下载更新（手动点击重启）」或手动点击「检查更新」时，向 GitHub Releases 官方白名单接口查询最新版本号并下载校验过的安装包，且可在菜单栏设置中随时关闭。

## 参与贡献

欢迎提交 Issue 与 Pull Request，请先阅读 [CONTRIBUTING.md](./CONTRIBUTING.md) 与 [docs/RELEASE_WORKFLOW.md](./docs/RELEASE_WORKFLOW.md)：

1. 从 `main` 创建规范分支（如 `feat/your-feature` 或 `fix/your-fix`），提交遵循简体中文 Conventional Commits。
2. 提交前确保 `swift test` 与 `./scripts/build_app.sh` 全部通过且零编译警告。
3. 若改动了扫描、清理、提权或自动更新逻辑，请在 `SelfTestRunner` 或 `Tests/MacAppCleanerTests` 中补充对应回归用例，并同步更新相关文档。

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
