# MacAppCleaner

[![Build & Safety Audit CI](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014.0%2B-blue)
![Swift](https://img.shields.io/badge/swift-5.10-orange)

**原生 Swift 打造的 macOS 一键安全体检、应用连根卸载、空间透视雷达、架构瘦身与开发者全栈清理工具**

[简体中文](./README.md) · [English](./README.en.md) · [MIT License](./LICENSE)

- **运行平台**：macOS 14.0+（Universal 双架构：Apple Silicon `arm64` + Intel `x86_64`）
- **技术架构**：纯 Apple 公开原生框架（`SwiftUI` + `AppKit` + `Quartz` + `Security` + `ServiceManagement` + `CryptoKit` + `UserNotifications`），零第三方依赖、零 `xcselect` 命令行工具弹窗依赖
- **隐私与安全**：面向小白全方位防误伤设计、零联网遥测、零静默强杀进程、零 `rm -rf` 物理直删、支持单条/整批 **「一键放回原处」** 还原；扫描全程启用 Darwin `IOPOL_THROTTLE` 磁盘礼让与有界并发，不影响其他软件流畅运行

![MacAppCleaner 一键安全体检首页](docs/screenshots/smart-care.png)

## 目录

- [界面预览](#界面预览)
- [小白 30 秒安装指南（必看）](#小白-30-秒安装指南必看)
- [核心特性](#核心特性)
- [快捷键速查](#快捷键速查)
- [安全设计](#安全设计)
- [命令行自检](#命令行自检)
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
| **macOS 实用急救工具箱（快照释放 + 六大修复）** | **双向安全边界自检中心（81 / 81 全绿）** |
| ![macOS 实用急救工具箱](docs/screenshots/system-toolbox.png) | ![双向安全边界自检中心](docs/screenshots/safety-audit.png) |

<details>
<summary>展开查看：孤儿残留深度扫描界面</summary>

![孤儿残留深度扫描](docs/screenshots/orphan-cleaner.png)

</details>

## 小白 30 秒安装指南（必看）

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

### 2. 应用连根卸载（支持拖放 `.app` 卸载、来源标记与「重装保数据」模式）
- **随处拖放卸载与原生右键菜单**：支持将 `/Applications`、`~/Downloads` 或桌面上的任意第三方 `.app` 直接拖入窗口或程序坞（Dock）图标即刻穿透分析残留；自动标注 **「App Store」** 与 **「外部安装」** 来源标签，列表行支持原生右键快速预览、复制路径/Bundle ID 与加入白名单。
- **防丢未保存文档与聊天记录保护**：卸载运行中应用时仅发送温和退出信号，绝不静默强杀（若存在未保存文档会自动切至前台等待确认）；针对微信、飞书、钉钉、Navicat、Obsidian 等高敏本地数据软件内置显著提醒，提供 **「重装修复保数据」** 快捷策略。

### 3. 纯原生通用二进制架构无损瘦身（Universal Binary Thinning）
- 纯 Swift 原生解析 Mach-O Fat Header（零依赖 `/usr/bin/lipo`，未装 Xcode 开发工具的小白电脑开箱即用），安全剥离非本机芯片指令集切片；自动跳过 `_CodeSignature/CodeResources` 原始字节封签文件、App Store 签名应用及未安全退出的运行中应用，并强制通过 APFS 零拷贝在废纸篓留存原版备份，随时支持一键原子回滚。

### 4. 磁盘空间透视雷达 + 大文件与 SHA-256 精确去重（含 QuickLook 预览）
- **交互式圆环空间透视（Space Lens）**：基于内核级单遍 `fts_open` 极速测算层级占比并自动剔除 iCloud 云端虚高占位（`SF_DATALESS`）；未开启完全磁盘访问权限时提供 **免授权零弹窗模式**（自动跳过 19 处 TCC 隐私目录），配备中文目录解读、个人文件夹防整删安全锁、原生 QuickLook 快速预览与右键菜单。
- **大文件与流式 SHA-256 去重**：自动跳过未下载的 iCloud 云端占位文件、`.utm`/`.pvm` 虚拟机与 `.photoslibrary`/`.git` 包结构，拦截 `.kdbx`/`.keychain-db` 密码保险箱，禁止对 `.sqlite`/`.db` 数据库默认自动勾选副本；支持 QuickLook 一键预览、协作取消扫描，且每组重复文件强制保留至少 1 份原件。

### 5. 开发者全栈缓存、AI 编辑器插件去重与本地大模型巡检（四合一工作台）
- **全局工具缓存与闲置工程瘦身**：智能锁定 `JetBrains Rider / IntelliJ / PyCharm` 当前最高版本配置，清理旧版缓存及 `SwiftPM`、`CocoaPods`、`Homebrew`、`npm`、`NuGet` 缓存；支持按 30 天闲置阈值清理 `node_modules`、`.NET bin/obj`、`Swift .build` 等构建产物。
- **AI 编辑器与本地大模型巡检**：精准去重 `Cursor`、`VS Code`、`Windsurf`、`Trae` 升级后堆积的旧版本插件（锁定最新版与 `mcp.json`）；支持 `Ollama`（跨模型共享 `sha256-*` 权重块引用计数防误删 + 中断碎片识别）、`HuggingFace Hub` 与 `LM Studio` 模型空间管理。

### 6. 实用急救工具箱 + Time Machine 本地隐形快照释放
- 一键巡检并安全释放 macOS 启动盘上的 `com.apple.TimeMachine.*.local` 临时快照（治好“删了几十 GB 文件但可用空间不涨”的痛点，不影响外接备份盘）；内置 **刷新 DNS 缓存**、**修复右键「打开方式」重复与幽灵图标**、**重置访达缩略图缓存**、**清理用户字体乱码缓存**、**温和重启 Finder/Dock** 与 **清空敏感剪贴板** 六大零删文件急救工具。

### 7. 菜单栏实时磁盘 + 内存压力 + CPU 负载三合一速控中心
- 右上角菜单栏可按需组合显示 **APFS 可用容量**（含 6 小时防骚扰低空间预警）、**物理内存占用 %** 与 **Darwin CPU 实时负载 %**，设置页内置所见即所得状态栏预览胶囊与丝滑自适应窗口高度动画。
- 弹窗内支持 **内存 / CPU 双览切换**，自动聚合多进程前台应用（如 Chrome / Cursor 及其全部 Helper 子进程）真实物理内存与 CPU 足迹，所有退出与缓存释放操作均采用显式二次确认（仅发温和退出信号、绝不强杀）；后台隐藏时自动降频或停表，兼顾实时性与极低功耗。

### 8. 7 组聚合侧边栏 + 永久忽略白名单 + 一键放回原处 + 81 项安全自检
- 13 大核心功能收敛为 **7 组手风琴侧边栏**，配合文件图标 `NSCache` 缓存池与底部状态横幅自动收起（悬停暂停），120Hz 滚动与交互流畅跟手。
- 支持将不想清理的应用、缓存或孤儿存档加入 **永久忽略白名单**；所有清理记录均支持在「清理审计日志」中单条或整批 **「放回原处」**（含防覆盖同名新文件保护）；内置 **81 项双向防越界自动化回归自检**。

## 快捷键速查

| 快捷键 | 功能说明 |
| --- | --- |
| `⌘R` | 刷新 / 重新扫描当前所在功能模块 |
| `⌘F` | 聚焦当前页面搜索输入框 |
| `⌘O` | 打开文件面板选择外部 `.app` 执行连根卸载分析 |
| `⌘1` ~ `⌘8` | 快速切换左侧八大空间深度清理核心模块 |
| `⌘T` | 打开「实用急救工具箱」（释放本地快照与系统修复） |
| `⌘9` / `⌘0` | 打开「安全边界与忽略白名单」/「清理审计日志」 |
| `Esc` 或 `⌘[` | 在「磁盘空间透视」子目录中快速返回上一级目录 |

## 安全设计

1. **100% 废纸篓可逆机制与一键原位恢复**：全项目零 `rm -rf` 物理抹除调用。所有清理项均移入系统废纸篓并记录完整原路径，支持在「清理审计日志」一键放回原处；提权批量移入与还原采用逐条隔离执行，单条异常绝不短路影响其余条目。
2. **双向白名单 + 黑名单双层铁闸（`SafetyGuard`）**：任何待清理路径必须同时满足「命中受控清理目录正向白名单」且「未触碰 SIP 系统区、个人文稿 `~/Documents`、桌面文档、密码保险箱、钥匙串、SSH 密钥、iCloud 云盘、容器虚拟磁盘及 AI 密钥黑名单」。
3. **绝不静默强杀与反干扰磁盘礼让**：卸载/瘦身前仅发送温和退出信号保护未保存文档；所有重型扫描默认开启 Darwin `IOPOL_THROTTLE` 磁盘礼让与有界并发，后台静默驻留零定时遍历废纸篓，不拖慢 IDE、浏览器与系统整体流畅度。
4. **零网络请求**：不包含任何统计 SDK、崩溃上报或联网更新逻辑，所有扫描与清理 100% 在本地离线完成。

## 命令行自检

无需打开界面即可跑完整的 81 项安全边界与性能回归套件，适合接入 CI 或发布前校验：

```bash
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

## 从源码编译与打包

环境要求：**macOS 14.0+**，已安装 Xcode 或 **Xcode Command Line Tools**（`xcode-select --install`）。

```bash
# 1. 编译 Release 二进制、执行全部 81 项安全边界自检并生成 dist/MacAppCleaner.app
./scripts/build_app.sh

# 2. 一键生成带小白图文指南 PDF 的 dist/MacAppCleaner.dmg 与免拦解压版 dist/MacAppCleaner.zip
./scripts/build_dmg.sh --skip-build --open
```

> **支持开发者证书正式公证（彻底消除首次打开弹窗）**：若你拥有 Apple Developer Program 账号（无需上架 App Store），在打包前设置 `APPLE_SIGNING_IDENTITY`、`APPLE_ID`、`APPLE_TEAM_ID`、`APPLE_APP_SPECIFIC_PASSWORD` 环境变量，`build_app.sh` 与 `build_dmg.sh` 将自动启用 Hardened Runtime 正式签名、提交 `notarytool` 公证并将离线票据钉入 DMG。

### GitHub Actions 自动发版

推送 `v*` 形式标签即可由 CI 自动编译、跑通 81 项安全自检、内置《首次打不开请点我（图文指南）.pdf》并上传 `MacAppCleaner.zip` 与 `MacAppCleaner.dmg` 到 GitHub Release：

```bash
git tag v1.4.0
git push origin main --tags
```

## 项目目录结构

```text
MacAppCleaner/
├── Package.swift                  # SwiftPM 包定义（零外部依赖，纯系统原生框架）
├── docs/screenshots/              # README 界面预览截图（不打入 .app 包体）
├── Resources/
│   └── Info.plist                 # 应用元数据、版本号与 Dock 拖放 .app 声明
├── Sources/MacAppCleaner/
│   ├── MacAppCleanerApp.swift     # 应用生命周期、84pt 窗口事件引擎、菜单栏与全局快捷键
│   ├── Core/                      # 安全守卫、POSIX fts、I/O 礼让调度、QuickLook、图标缓存、CPU/内存/磁盘监控与 81 项自检套件
│   ├── Models/                    # 数据模型与多维排序规则
│   ├── ViewModels/                # 主协调器 AppViewModel 与独立领域 Store（SpaceLensStore / DevCleanerStore / SystemToolboxStore）
│   └── Views/                     # Nordic Slate & Royal Indigo 设计系统、7 组聚合侧边栏、菜单栏与开发者专清子模块视图
├── scripts/
│   ├── generate_icon.swift        # 基于 CoreGraphics / ImageIO 动态绘制生成 AppIcon.icns
│   ├── generate_dmg_assets.swift  # 动态绘制 DMG Retina 引导背景与矢量《首次打不开请点我.pdf》
│   ├── build_app.sh               # Release 编译 + 81 项安全自检 + 原子组装签名 .app
│   └── build_dmg.sh               # 一键生成带图文指南的 .dmg 镜像与免拦解压版 .zip
└── .github/workflows/ci.yml       # 构建 + 81 项自检 CI，打 tag 时自动发布小白友好版 Release
```

## 常见问题

**Q：下载后双击提示「未打开 MacAppCleaner / Apple 无法验证」怎么办？**
**千万别点蓝色的「移到废纸篓」！** 点击左边的 **「完成」**，然后打开 **「系统设置 → 隐私与安全性」** 往下拉到底部，点击 **「仍要打开」** 验证开机密码即可（仅首次需要，之后永久正常打开）。安装包内也附带了图文对照版《首次打不开请点我（图文指南）.pdf》。

**Q：为什么某些应用的残留扫不出来？**
`~/Library/Containers`、`Group Containers` 等目录受 TCC 保护，需授予「完全磁盘访问权限」；授权后重新扫描即可。

**Q：清理后后悔了怎么还原？**
所有被清理项都安全移入系统废纸篓。打开左侧 **「清理审计日志」**，点击任意单条或整批记录右侧的 **「放回原处」** 即可一键自动归位（若原处已产生同名新文件会自动跳过防覆盖）。

**Q：应用会联网吗？**
不会。代码中没有任何网络请求、统计 SDK、崩溃上报或自动更新逻辑。

## 参与贡献

欢迎提交 Issue 与 Pull Request：

1. Fork 并创建特性分支（`git checkout -b feature/your-feature`）。
2. 保证 `./scripts/build_app.sh` 通过（其中包含 81 项安全边界自检）。
3. 若改动了扫描或清理逻辑，请在 `SelfTestRunner` 自检套件中补充对应回归用例。

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
