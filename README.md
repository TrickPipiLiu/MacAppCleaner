# MacAppCleaner

[![Build & Safety Audit CI](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014.0%2B-blue)
![Swift](https://img.shields.io/badge/swift-5.10-orange)

**原生 Swift 打造的 macOS 应用深度卸载、开发者全栈缓存瘦身与系统守护工具**

[简体中文](./README.md) · [English](./README.en.md) · [MIT License](./LICENSE)

- **运行平台**：macOS 14.0+（Apple Silicon / Intel）
- **技术架构**：纯 Apple 公开原生框架（`SwiftUI` + `AppKit` + `Security` + `ServiceManagement`），零第三方依赖
- **隐私与安全**：零联网遥测、零 `rm -rf` 物理直删、双向白名单与黑名单隔离保护

## 目录

- [快速开始](#快速开始)
- [核心特性](#核心特性)
- [使用指南](#使用指南)
- [安全设计](#安全设计)
- [命令行自检](#命令行自检)
- [安装与打包](#安装与打包)
- [项目目录结构](#项目目录结构)
- [常见问题](#常见问题)
- [参与贡献](#参与贡献)
- [开源协议](#开源协议)

## 快速开始

1. 从 [Releases](https://github.com/TrickPipiLiu/MacAppCleaner/releases) 下载 `MacAppCleaner.dmg`，拖入 `Applications`。
2. 首次启动前清除隔离属性（开源构建为 Ad-hoc 签名，未做 Apple 公证）：

```bash
xattr -cr /Applications/MacAppCleaner.app
open /Applications/MacAppCleaner.app
```

3. 在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中勾选 `MacAppCleaner`，否则 `~/Library/Containers` 等受保护目录会扫描不全。
4. 从左侧边栏选择模块 → 扫描 → 勾选条目 → 确认清理。所有删除动作都只把文件移入废纸篓。

## 核心特性

### 1. 应用连根卸载（支持「本体 + 关联残留」总体积排序）
- **多维指纹穿透识别**：融合 `Info.plist`、`Security.framework` 开发者签名 `TeamIdentifier` 与 `/var/db/receipts/*.bom` 安装收据清单，将关联文件划分为 **精确匹配**、**高置信关联** 与 **疑似关联（默认不勾选）** 三级。
- **隐形空间大户排序**：后台高并发预计算每款应用的关联残留体积，支持按 **合并总体积（本体 + 残留）**、**关联残留体积**、**应用本体大小** 等多维度实时排序。

### 2. 日常系统与应用垃圾清理（不退登录 · 不碰聊天记录）
- 覆盖第三方软件日常运行缓存（`~/Library/Caches`）、微信/办公等沙盒应用内部纯临时缓存（`Data/Library/Caches`，100% 物理隔离聊天数据库与 `Data/Documents`）、历史崩溃转储日志（`DiagnosticReports`）、已退出应用窗口快照，以及 `~/Downloads` 遗留的 `.dmg` / `.pkg` 安装镜像（默认不自动勾选）。

### 3. 大文件雷达与 SHA-256 精确重复文件去重
- **大体积文件雷达**：按 50MB / 100MB / 250MB / 500MB / 1GB 阈值快速定位冷门视频、归档与磁盘镜像，自动跳过 `.app`、`.photoslibrary`、`.git` 等包结构，默认全部不勾选。
- **三级流式 SHA-256 精确去重**：采用「精确字节数分组 → 首尾 64KB 预采样 → 全文件 1MB 流式 SHA-256」流水线杜绝误判，并内置 **硬性防呆锁：每组强制保留至少 1 份原件，绝不允许整组删空**。

### 4. 开发者缓存与项目空间瘦身（三合一工作台）
- **全局工具与包管理缓存**：智能解析 `JetBrains Rider / IntelliJ / PyCharm / GoLand / WebStorm` 多版本目录，**强制锁定保护本机最新活跃版本的配置与插件目录**，安全勾选历史旧版缓存与日志；覆盖 `SwiftPM`、`CocoaPods`、`Homebrew`、`npm`（完整保留 `~/.npmrc` 私有源 Token）及 `.NET NuGet` HTTP 缓存。
- **闲置工程编译产物扫描**：按 7 / 14 / **30** / 60 / 90 天源码未修改阈值检索本地工作区的 `node_modules`、`.NET bin/obj`、`Swift .build`、`.next/.nuxt` 与 `target/.gradle`；强制校验同级项目清单文件（`.csproj` / `package.json` / `Package.swift` / `Cargo.toml`），绝不误伤手写 `bin` 脚本目录。
- **iOS Simulator 与 Docker 无损瘦身引导**：识别已淘汰（`Unavailable`）或长期闲置的 `CoreSimulator` 设备实例与共享符号缓存（运行中模拟器强制加锁）；**硬编码锁定保护 `Docker.raw` / `OrbStack` / `Colima` 底层虚拟磁盘防毁库**，对比展示 APFS 物理块占用与稀疏逻辑上限，并提供不伤本地数据库卷（Volumes）的无损清理能力。

### 5. 历史孤儿残留深度扫描与系统级服务巡检
- 结合 `/Applications`、`~/Applications` 与 Spotlight 全盘索引识别无主容器与失效启动项；集中管理第三方 `LaunchDaemons`、`LaunchAgents`、特权助手与 `.pkg` 收据，清理前自动执行 `launchctl bootout` 优雅停服。

### 6. 开机静默驻留菜单栏（`SMAppService`）与 62 项安全边界自检中心
- 支持随 macOS 登录以 `.accessory` 模式静默常驻菜单栏监听 `~/.Trash`（拖入应用即弹窗清理残留，自动豁免覆盖升级）；内置 **62 项防越界与防误删回归自检** 与纯只读「自定义路径防越界模拟器」。

## 使用指南

左侧边栏共 9 个功能视图，每个模块的扫描都是「按需触发」的显式操作，不会在后台偷偷跑。

### 应用连根卸载
- 进入模块即自动列出 `/Applications` 与 `~/Applications` 下的第三方应用（系统自带应用默认排除），并在后台并发计算每款应用的「本体 + 关联残留」体积。
- 顶部搜索框按显示名、`Bundle` 名、`Bundle Identifier` 过滤；排序菜单可切换总体积 / 残留体积 / 本体体积 / 名称 / 最近更新。
- 选中应用后右侧列出关联残留，按 **精确匹配 / 高置信关联 / 疑似关联** 分组；疑似项默认不勾选，需要人工确认后再手动加上。
- 点击清理弹出确认清单，确认后统一移入废纸篓。

### 日常垃圾清理与大文件/重复去重
- **日常垃圾清理**：自动区分可直接回收的纯缓存/崩溃日志与宿主运行中缓存；`~/Downloads` 下的 `.dmg` / `.pkg` 安装包默认不勾选，确认已安装后再勾选移入废纸篓。
- **大文件与重复去重**：支持添加自定义巡检文件夹（如 `~/Downloads`、`~/Movies`），自由切换大文件体积阈值；在「重复文件精准去重」页签中，每组至少锁定保留 1 份原始文件无法勾选，从根源上防止把唯一原件删掉。

### 开发者缓存与项目瘦身
包含三个子页签：

- **全局工具与包缓存**：扫描后按生态（JetBrains / SwiftPM / CocoaPods / Homebrew / npm / NuGet）筛选。当前安装的最高版本 JetBrains 配置与插件目录会被锁定并单独提示，只能勾选历史版本缓存与日志。
- **闲置项目产物**：先添加项目根目录（选择后会被记住，下次自动加载），再选闲置阈值（7 / 14 / **30（推荐）** / 60 / 90 天或显示全部）。扫描会校验同级清单文件，缺少 `package.json` / `.csproj` / `Package.swift` / `Cargo.toml` 的目录不会命中。
- **模拟器与 Docker 空间**：展示每个模拟器实例的状态（运行中锁定 / 系统已淘汰 / 已闲置 N 天）与共享符号缓存体积；Docker 区块对比虚拟磁盘的 APFS 物理占用与逻辑上限，并提供只清理可回收镜像与构建缓存、不触碰 Volumes 的 `prune` 操作。

### 孤儿残留清理
扫描现存应用白名单之外的遗留：无主 `Containers` / `Group Containers`、失效偏好设置、指向已丢失可执行文件的启动项。按分组勾选后清理。

### 后台服务与收据
统一列出第三方 `LaunchDaemons`、`LaunchAgents`、`PrivilegedHelperTools` 与 `/var/db/receipts`。筛选器支持「全部第三方项 / 仅孤儿失效项 / 系统守护 / 登录代理 / 特权助手 / 安装收据」。清理系统级守护进程前会先 `launchctl bootout` 停服，涉及 `root` 属主的条目会请求一次管理员授权。

### 废纸篓监听与自启
- 开启随登录自启后，应用以 `.accessory` 模式静默驻留菜单栏并监听 `~/.Trash`；把 `.app` 拖进废纸篓会自动弹窗提示清理其关联残留。
- 可选「关闭窗口后隐藏 Dock 图标」，只保留菜单栏入口；菜单栏图标可随时呼出主窗口。

### 安全边界自检
- 一键运行 62 项回归自检，逐条显示通过 / 拦截原因。
- 自定义路径探测器是纯只读沙盒模拟：输入任意路径即可看到它是否命中正向白名单、是否触碰黑名单，不会产生任何文件操作。

### 清理审计日志
每次清理都会记录时间、目标名称、操作类型、释放体积与逐条「原路径 → 废纸篓路径」映射。需要还原时，在废纸篓里按原路径找回即可（历史记录里保留了完整原路径）。

## 安全设计

1. **100% 废纸篓回收机制**：全项目零 `rm -rf` 物理抹除调用。普通目录通过 `FileManager.trashItem` 移入废纸篓；涉及 `root` 属主的系统级残留通过单次管理员授权执行防符号链接穿透（`/bin/mv -n --` + `/usr/sbin/chown -Rh --`）安全迁入用户废纸篓，并在「清理审计日志」完整留存原路径以便随时还原。
2. **双向白名单 + 黑名单双层铁闸（`SafetyGuard`）**：任何待清理路径必须同时满足「命中受控清理目录正向白名单」且「未触碰 SIP 系统区、个人文稿 `~/Documents`、桌面、钥匙串、SSH 密钥、iCloud 云盘及开发者凭证黑名单」。
3. **零网络请求**：不包含任何统计 SDK、崩溃上报或联网更新逻辑，所有扫描与清理 100% 在本地离线完成。

## 命令行自检

无需打开界面即可跑完整的安全边界回归套件，适合接入 CI 或发布前校验：

```bash
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

退出码非 0 表示存在越界或误删风险，需要修复后再发布。

## 安装与打包

### 方式一：下载预编译 DMG 安装包
1. 前往本仓库 **Releases** 页面下载最新 `MacAppCleaner.dmg`（附 `.sha256` 校验文件）。
2. 双击打开镜像，将 `MacAppCleaner` 拖拽至右侧 `Applications` 文件夹。
3. **首次打开提示（Gatekeeper）**：由于开源构建默认使用本地 Ad-hoc 签名而未绑定付费 Apple Developer ID 公证，首次启动如遇 macOS 提示“无法验证开发者”，可在终端执行以下命令移除隔离扩展属性后正常打开：

```bash
xattr -cr /Applications/MacAppCleaner.app
open /Applications/MacAppCleaner.app
```

4. 建议在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中勾选 `MacAppCleaner`，以便完整扫描 `~/Library/Containers` 沙盒容器残留。

### 方式二：从源码编译与打包 DMG

环境要求：**macOS 14.0+**，已安装 Xcode 或 **Xcode Command Line Tools**（`xcode-select --install`）。

```bash
# 1. 编译 Release 二进制、执行全部 53 项安全边界自检并生成 dist/MacAppCleaner.app
./scripts/build_app.sh

# 2. （可选）一键生成带 Applications 软链与 Retina 引导背景的 dist/MacAppCleaner.dmg
./scripts/build_dmg.sh --skip-build --open

# 3. 单独运行命令行安全边界回归自检套件
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

### 方式三：GitHub Actions 自动发版

推送 `v*` 形式标签即可由 CI 自动构建 DMG、生成 `.sha256` 并创建 GitHub Release：

```bash
git tag v1.0.0
git push origin v1.0.0
```

## 项目目录结构

```text
MacAppCleaner/
├── Package.swift                  # SwiftPM 包定义（零外部依赖，纯系统原生框架）
├── Resources/
│   └── Info.plist                 # 应用元数据与最低系统版本声明
├── Sources/MacAppCleaner/
│   ├── MacAppCleanerApp.swift     # 应用生命周期、无标题栏窗口与菜单栏入口
│   ├── Core/                      # 安全守卫、签名解析、各模块扫描引擎、废纸篓服务与 53 项自检套件
│   ├── Models/                    # 数据模型与多维排序规则
│   ├── ViewModels/                # 全局状态编排与并发扫描调度
│   └── Views/                     # Nordic Slate & Royal Indigo 设计系统与 7 大功能视图
├── scripts/
│   ├── generate_icon.swift        # 基于 CoreGraphics / ImageIO 动态绘制生成 AppIcon.icns
│   ├── build_app.sh               # Release 编译 + 53 项安全自检 + 原子组装签名 .app
│   └── build_dmg.sh               # 一键生成带 Applications 软链与 Retina 背景的 .dmg 安装镜像
└── .github/workflows/ci.yml       # 构建 + 自检 CI，打 tag 时自动发布 Release
```

## 常见问题

**Q：提示「MacAppCleaner 已损坏，无法打开」或「无法验证开发者」？**
开源构建使用 Ad-hoc 签名，未做 Apple 公证。执行 `xattr -cr /Applications/MacAppCleaner.app` 后重新打开即可，不影响功能完整性。

**Q：为什么某些应用的残留扫不出来？**
`~/Library/Containers`、`Group Containers` 等目录受 TCC 保护，需授予「完全磁盘访问权限」；授权后重新扫描即可。也可以先关闭应用再扫，避免文件被占用。

**Q：清理时需要输入管理员密码吗？**
只有涉及 `root` 属主的系统级条目（如部分 `LaunchDaemons`、`PrivilegedHelperTools`、`.pkg` 收据）才需要一次授权。用户目录下的残留无需密码。

**Q：清理后怎么还原？**
所有被清理项都通过废纸篓删除。「清理审计日志」里保留了每条记录的原始路径与对应废纸篓路径，按原路径拖回即可复原。

**Q：会不会误删我自己的项目文件？**
`SafetyGuard` 采用双向校验：路径必须命中受控清理目录白名单，且不能触碰 SIP 系统区、`~/Documents`、桌面、钥匙串、SSH 密钥、iCloud 云盘等黑名单区域。项目产物扫描还要求同级存在清单文件（`package.json` / `.csproj` / `Package.swift` / `Cargo.toml`），手写的 `bin` 脚本目录不会被识别为构建产物。你可以用「安全边界自检 → 自定义路径探测器」先行验证任意路径。

**Q：应用会联网吗？**
不会。代码中没有任何网络请求、统计 SDK、崩溃上报或自动更新逻辑。

## 参与贡献

欢迎提交 Issue 与 Pull Request：

1. Fork 并创建特性分支（`git checkout -b feature/your-feature`）。
2. 保证 `./scripts/build_app.sh` 通过（其中包含 53 项安全边界自检）。
3. 若改动了扫描或清理逻辑，请在 `SafetyGuard` 自检套件中补充对应回归用例。
4. 提交 PR 并说明动机、实现方式与验证结果。

代码风格遵循 Swift 官方 API Design Guidelines，视图层沿用现有 `DesignSystem.swift` 中的设计令牌，不要引入第三方依赖。

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
