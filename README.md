# MacAppCleaner

**原生 Swift 打造的 macOS 应用深度卸载、开发者全栈缓存瘦身与系统守护工具**

[简体中文](./README.md) · [English](./README.en.md) · [MIT License](./LICENSE)

- **运行平台**：macOS 14.0+（Apple Silicon / Intel）
- **技术架构**：纯 Apple 公开原生框架（`SwiftUI` + `AppKit` + `Security` + `ServiceManagement`），零第三方依赖
- **隐私与安全**：零联网遥测、零 `rm -rf` 物理直删、双向白名单与黑名单隔离保护

## 核心特性

### 1. 应用连根卸载（支持「本体 + 关联残留」总体积排序）
- **多维指纹穿透识别**：融合 `Info.plist`、`Security.framework` 开发者签名 `TeamIdentifier` 与 `/var/db/receipts/*.bom` 安装收据清单，将关联文件划分为 **精确匹配**、**高置信关联** 与 **疑似关联（默认不勾选）** 三级。
- **隐形空间大户排序**：后台高并发预计算每款应用的关联残留体积，支持按 **合并总体积（本体 + 残留）**、**关联残留体积**、**应用本体大小** 等多维度实时排序。

### 2. 开发者缓存与项目空间瘦身（三合一工作台）
- **全局工具与包管理缓存**：智能解析 `JetBrains Rider / IntelliJ / PyCharm / GoLand / WebStorm` 多版本目录，**强制锁定保护本机最新活跃版本的配置与插件目录**，安全勾选历史旧版缓存与日志；覆盖 `SwiftPM`、`CocoaPods`、`Homebrew`、`npm`（完整保留 `~/.npmrc` 私有源 Token）及 `.NET NuGet` HTTP 缓存。
- **闲置工程编译产物扫描**：按 7 / 14 / **30** / 60 / 90 天源码未修改阈值检索本地工作区的 `node_modules`、`.NET bin/obj`、`Swift .build`、`.next/.nuxt` 与 `target/.gradle`；强制校验同级项目清单文件（`.csproj` / `package.json` / `Package.swift` / `Cargo.toml`），绝不误伤手写 `bin` 脚本目录。
- **iOS Simulator 与 Docker 无损瘦身引导**：识别已淘汰（`Unavailable`）或长期闲置的 `CoreSimulator` 设备实例与共享符号缓存（运行中模拟器强制加锁）；**硬编码锁定保护 `Docker.raw` / `OrbStack` / `Colima` 底层虚拟磁盘防毁库**，对比展示 APFS 物理块占用与稀疏逻辑上限，并提供不伤本地数据库卷（Volumes）的无损清理能力。

### 3. 历史孤儿残留深度扫描
- 结合 `/Applications`、`~/Applications` 与 Spotlight 全盘索引建立现存应用白名单，精准揪出早年直接拖进废纸篓未清干净的无主沙盒容器、偏好设置及指向已丢失可执行文件的失效启动项。

### 4. 系统级后台服务与 `.pkg` 收据巡检
- 集中检视第三方 `LaunchDaemons`、`LaunchAgents`、`PrivilegedHelperTools` 与 `/var/db/receipts`，清理系统级守护进程前自动执行 `launchctl bootout` 优雅停服。

### 5. 开机静默驻留菜单栏（`SMAppService`）与废纸篓联动
- 支持随 macOS 登录以 `.accessory` 模式静默常驻菜单栏实时监听 `~/.Trash`；将第三方 `.app` 拖入废纸篓时自动识别并唤醒残留清理抽屉（自动豁免同应用版本覆盖升级）。

### 6. 可视化「双向安全边界自检中心」
- 内置 **53 项防越界与防误删回归自检**（支持界面内一键运行及 `--self-test` 命令行校验），并提供纯只读「自定义路径防越界沙盒模拟器」，实时展示每条路径的放行或拦截依据。

## 安全与隐私承诺

1. **100% 废纸篓回收机制**：全项目零 `rm -rf` 物理抹除调用。普通目录通过 `FileManager.trashItem` 移入废纸篓；涉及 `root` 属主的系统级残留通过单次管理员授权执行防符号链接穿透（`/bin/mv -n --` + `/usr/sbin/chown -Rh --`）安全迁入用户废纸篓，并在「清理审计日志」完整留存原路径以便随时还原。
2. **双向白名单 + 黑名单双层铁闸（`SafetyGuard`）**：任何待清理路径必须同时满足「命中受控清理目录正向白名单」且「未触碰 SIP 系统区、个人文稿 `~/Documents`、桌面、钥匙串、SSH 密钥、iCloud 云盘及开发者凭证黑名单」。
3. **零网络请求**：不包含任何统计 SDK、崩溃上报或联网更新逻辑，所有扫描与清理 100% 在本地离线完成。

## 安装与首次运行说明

### 方式一：下载预编译 DMG 安装包
1. 前往本仓库 **Releases** 页面下载最新 `MacAppCleaner.dmg`。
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
└── scripts/
    ├── generate_icon.swift        # 基于 CoreGraphics / ImageIO 动态绘制生成 AppIcon.icns
    ├── build_app.sh               # Release 编译 + 53 项安全自检 + 原子组装签名 .app
    └── build_dmg.sh               # 一键生成带 Applications 软链与 Retina 背景的 .dmg 安装镜像
```

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
