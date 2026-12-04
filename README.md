# MacAppCleaner

[![Build & Safety Audit CI](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/TrickPipiLiu/MacAppCleaner/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014.0%2B-blue)
![Swift](https://img.shields.io/badge/swift-5.10-orange)

**原生 Swift 打造的 macOS 应用深度卸载、日常垃圾清理、SHA-256 重复去重与开发者全栈瘦身工具**

[简体中文](./README.md) · [English](./README.en.md) · [MIT License](./LICENSE)

- **运行平台**：macOS 14.0+（Apple Silicon / Intel）
- **技术架构**：纯 Apple 公开原生框架（`SwiftUI` + `AppKit` + `Security` + `ServiceManagement` + `CryptoKit`），零第三方依赖
- **隐私与安全**：零联网遥测、零 `rm -rf` 物理直删、双向白名单与黑名单隔离保护

## 目录

- [小白 30 秒安装指南（必看）](#小白-30-秒安装指南必看)
- [核心特性](#核心特性)
- [使用指南](#使用指南)
- [安全设计](#安全设计)
- [命令行自检](#命令行自检)
- [从源码编译与打包](#从源码编译与打包)
- [项目目录结构](#项目目录结构)
- [常见问题](#常见问题)
- [参与贡献](#参与贡献)
- [开源协议](#开源协议)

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

### 1. 应用连根卸载（支持「本体 + 关联残留」总体积排序）
- **多维指纹穿透识别**：融合 `Info.plist`、`Security.framework` 开发者签名 `TeamIdentifier` 与 `/var/db/receipts/*.bom` 安装收据清单，将关联文件划分为 **精确匹配**、**高置信关联** 与 **疑似关联（默认不勾选）** 三级。
- **隐形空间大户排序**：基于 Darwin C 级 `fts_open` 物理遍历与内存快照索引，后台高并发秒级预计算每款应用的关联残留体积，支持按 **合并总体积（本体 + 残留）**、**关联残留体积**、**应用本体大小** 等多维度实时排序。

### 2. 日常系统与应用垃圾清理（不退登录 · 不碰聊天记录）
- 覆盖第三方软件日常运行缓存（`~/Library/Caches`）、微信/办公等沙盒应用内部纯临时缓存（`Data/Library/Caches`，100% 物理隔离聊天数据库与 `Data/Documents`）、历史崩溃转储日志（`DiagnosticReports`）、已退出应用窗口快照，以及 `~/Downloads` 遗留的 `.dmg` / `.pkg` 安装镜像（默认不自动勾选）。

### 3. 大文件雷达与 SHA-256 精确重复文件去重
- **大体积文件雷达**：按 50MB / 100MB / 250MB / 500MB / 1GB 阈值快速定位冷门视频、归档与磁盘镜像，自动跳过 `.app`、`.photoslibrary`、`.git` 等包结构，默认全部不勾选。
- **三级多核流式 SHA-256 精确去重**：采用「精确字节数分组 → 多核首尾 64KB 预采样 → 多核全文件 1MB 流式 SHA-256」流水线杜绝误判，并内置 **硬性防呆锁：每组强制保留至少 1 份原件，绝不允许整组删空**。

### 4. 开发者缓存与项目空间瘦身（三合一工作台）
- **全局工具与包管理缓存**：智能解析 `JetBrains Rider / IntelliJ / PyCharm / GoLand / WebStorm` 多版本目录，**强制锁定保护本机最新活跃版本的配置与插件目录**，安全勾选历史旧版缓存与日志；覆盖 `SwiftPM`、`CocoaPods`、`Homebrew`、`npm`（完整保留 `~/.npmrc` 私有源 Token）及 `.NET NuGet` HTTP 缓存。
- **闲置工程编译产物扫描**：按 7 / 14 / **30** / 60 / 90 天源码未修改阈值检索本地工作区的 `node_modules`、`.NET bin/obj`、`Swift .build`、`.next/.nuxt` 与 `target/.gradle`；强制校验同级项目清单文件（`.csproj` / `package.json` / `Package.swift` / `Cargo.toml`），绝不误伤手写 `bin` 脚本目录。
- **iOS Simulator 与 Docker 无损瘦身引导**：识别已淘汰（`Unavailable`）或长期闲置的 `CoreSimulator` 设备实例与共享符号缓存（运行中模拟器强制加锁）；**硬编码锁定保护 `Docker.raw` / `OrbStack` / `Colima` 底层虚拟磁盘防毁库**，对比展示 APFS 物理块占用与稀疏逻辑上限，并提供不伤本地数据库卷（Volumes）的无损清理能力。

### 5. 历史孤儿残留深度扫描与系统级服务巡检
- 结合 `/Applications`、`~/Applications` 与 Spotlight 全盘索引识别无主容器与失效启动项；集中管理第三方 `LaunchDaemons`、`LaunchAgents`、特权助手与 `.pkg` 收据，清理前自动执行 `launchctl bootout` 优雅停服。

### 6. 开机静默驻留菜单栏（`SMAppService`）与 64 项安全边界自检中心
- 支持随 macOS 登录以 `.accessory` 模式静默常驻菜单栏监听 `~/.Trash`（拖入应用即弹窗清理残留，自动豁免覆盖升级）；内置 **64 项防越界与防误删回归自检** 与纯只读「自定义路径防越界模拟器」。

## 使用指南

左侧边栏共 9 个功能视图，每个模块的扫描都是「按需触发」的显式操作，不会在后台偷偷跑；双击顶部 `84pt` 栏任意空白或标题区域可在桌面铺满放大与默认窗口尺寸间平滑切换。

### 应用连根卸载
- 进入模块即自动列出 `/Applications` 与 `~/Applications` 下的第三方应用（系统自带应用默认排除），并在后台并发计算每款应用的「本体 + 关联残留」体积。
- 顶部搜索框按显示名、`Bundle` 名、`Bundle Identifier` 过滤；排序菜单可切换总体积 / 残留体积 / 本体体积 / 名称 / 最近更新。
- 选中应用后右侧列出关联残留，按 **精确匹配 / 高置信关联 / 疑似关联** 分组；疑似项默认不勾选，需要人工确认后再手动加上。

### 日常垃圾清理与大文件/重复去重
- **日常垃圾清理**：自动区分可直接回收的纯缓存/崩溃日志与宿主运行中缓存；`~/Downloads` 下的 `.dmg` / `.pkg` 安装包默认不勾选，确认已安装后再勾选移入废纸篓。
- **大文件与重复去重**：支持添加自定义巡检文件夹（如 `~/Downloads`、`~/Movies`），自由切换大文件体积阈值；在「重复文件精准去重」页签中，每组至少锁定保留 1 份原始文件无法勾选，从根源上防止把唯一原件删掉。

### 开发者缓存与项目瘦身
- **全局工具与包缓存**：扫描后按生态筛选。当前安装的最高版本 JetBrains 配置与插件目录会被锁定并单独提示，只能勾选历史版本缓存与日志。
- **闲置项目产物**：选择项目根目录后按闲置阈值扫描，缺少 `package.json` / `.csproj` / `Package.swift` / `Cargo.toml` 的目录不会命中。
- **模拟器与 Docker 空间**：展示模拟器状态与共享符号缓存体积；提供只清理可回收镜像与构建缓存、不触碰 Volumes 的 `prune` 操作。

### 孤儿残留、后台服务与自检日志
- **孤儿残留清理**：扫描现存应用白名单之外的无主容器、偏好设置与失效启动项。
- **后台服务与收据**：集中管理第三方 `LaunchDaemons`、`LaunchAgents`、`PrivilegedHelperTools` 与 `/var/db/receipts`，涉及 `root` 属主的条目清理时请求一次授权。
- **安全边界自检与清理审计日志**：一键运行 64 项回归自检或测试任意自定义路径；每次清理均完整记录「原路径 → 废纸篓路径」，随时可按原路径拖回还原。

## 安全设计

1. **100% 废纸篓回收机制**：全项目零 `rm -rf` 物理抹除调用。普通目录通过 `FileManager.trashItem` 移入废纸篓；涉及 `root` 属主的系统级残留通过单次管理员授权执行防符号链接穿透（`/bin/mv -n --` + `/usr/sbin/chown -Rh --`）安全迁入用户废纸篓。
2. **双向白名单 + 黑名单双层铁闸（`SafetyGuard`）**：任何待清理路径必须同时满足「命中受控清理目录正向白名单」且「未触碰 SIP 系统区、个人文稿 `~/Documents`、桌面、钥匙串、SSH 密钥、iCloud 云盘及开发者凭证黑名单」。
3. **零网络请求**：不包含任何统计 SDK、崩溃上报或联网更新逻辑，所有扫描与清理 100% 在本地离线完成。

## 命令行自检

无需打开界面即可跑完整的 64 项安全边界与性能回归套件，适合接入 CI 或发布前校验：

```bash
./dist/MacAppCleaner.app/Contents/MacOS/MacAppCleaner --self-test
```

## 从源码编译与打包

环境要求：**macOS 14.0+**，已安装 Xcode 或 **Xcode Command Line Tools**（`xcode-select --install`）。

```bash
# 1. 编译 Release 二进制、执行全部 64 项安全边界自检并生成 dist/MacAppCleaner.app
./scripts/build_app.sh

# 2. 一键生成带小白图文指南 PDF 的 dist/MacAppCleaner.dmg 与免拦解压版 dist/MacAppCleaner.zip
./scripts/build_dmg.sh --skip-build --open
```

> **支持开发者证书正式公证（彻底消除首次打开弹窗）**：若你拥有 Apple Developer Program 账号（无需上架 App Store），在打包前设置 `APPLE_SIGNING_IDENTITY`、`APPLE_ID`、`APPLE_TEAM_ID`、`APPLE_APP_SPECIFIC_PASSWORD` 环境变量，`build_app.sh` 与 `build_dmg.sh` 将自动启用 Hardened Runtime 正式签名、提交 `notarytool` 公证并将离线票据钉入 DMG。

### GitHub Actions 自动发版

推送 `v*` 形式标签即可由 CI 自动编译、跑通 64 项安全自检、内置《首次打不开请点我（图文指南）.pdf》并上传 `MacAppCleaner.zip` 与 `MacAppCleaner.dmg` 到 GitHub Release：

```bash
git tag v1.1.0
git push origin main --tags
```

## 项目目录结构

```text
MacAppCleaner/
├── Package.swift                  # SwiftPM 包定义（零外部依赖，纯系统原生框架）
├── Resources/
│   └── Info.plist                 # 应用元数据与最低系统版本声明
├── Sources/MacAppCleaner/
│   ├── MacAppCleanerApp.swift     # 应用生命周期、84pt 沉浸式窗口事件引擎与菜单栏入口
│   ├── Core/                      # 安全守卫、POSIX fts 引擎、各模块并发扫描器与 64 项自检套件
│   ├── Models/                    # 数据模型与多维排序规则
│   ├── ViewModels/                # 全局状态编排、预缓存排序与并发扫描调度
│   └── Views/                     # Nordic Slate & Royal Indigo 设计系统与 9 大功能视图
├── scripts/
│   ├── generate_icon.swift        # 基于 CoreGraphics / ImageIO 动态绘制生成 AppIcon.icns
│   ├── generate_dmg_assets.swift  # 动态绘制 DMG Retina 引导背景与矢量《首次打不开请点我.pdf》
│   ├── build_app.sh               # Release 编译 + 64 项安全自检 + 原子组装签名 .app
│   └── build_dmg.sh               # 一键生成带图文指南的 .dmg 镜像与免拦解压版 .zip
└── .github/workflows/ci.yml       # 构建 + 64 项自检 CI，打 tag 时自动发布小白友好版 Release
```

## 常见问题

**Q：下载后双击提示「未打开 MacAppCleaner / Apple 无法验证」怎么办？**
**千万别点蓝色的「移到废纸篓」！** 点击左边的 **「完成」**，然后打开 **「系统设置 → 隐私与安全性」** 往下拉到底部，点击 **「仍要打开」** 验证开机密码即可（仅首次需要，之后永久正常打开）。安装包内也附带了图文对照版《首次打不开请点我（图文指南）.pdf》。

**Q：为什么某些应用的残留扫不出来？**
`~/Library/Containers`、`Group Containers` 等目录受 TCC 保护，需授予「完全磁盘访问权限」；授权后重新扫描即可。

**Q：清理时需要输入管理员密码吗？**
只有涉及 `root` 属主的系统级条目（如部分 `LaunchDaemons`、`PrivilegedHelperTools`、`.pkg` 收据）才需要一次授权。用户目录下的残留无需密码。

**Q：清理后怎么还原？**
所有被清理项都通过废纸篓删除。「清理审计日志」里保留了每条记录的原始路径与对应废纸篓路径，按原路径拖回即可复原。

**Q：应用会联网吗？**
不会。代码中没有任何网络请求、统计 SDK、崩溃上报或自动更新逻辑。

## 参与贡献

欢迎提交 Issue 与 Pull Request：

1. Fork 并创建特性分支（`git checkout -b feature/your-feature`）。
2. 保证 `./scripts/build_app.sh` 通过（其中包含 64 项安全边界自检）。
3. 若改动了扫描或清理逻辑，请在 `SelfTestRunner` 自检套件中补充对应回归用例。

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
