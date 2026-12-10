# MacAppCleaner 全方位安全加固与评审优化计划

> 文档版本：v1.0  
> 制定日期：2026-12-10  
> 评审视角：资深架构工程师 · 资深安全工程师 · 资深开发工程师 · 资深高级产品经理 · 资深 UI 设计师  
> 核心原则：**零误删、100% 可逆、对小白友好、对系统克制、先文档后实现、每阶段可独立验证**

---

## 一、背景与总体目标

`MacAppCleaner` 已具备扎实的底层安全与性能基础（`SafetyGuard` 正向白名单 + 系统黑名单双层铁闸、100% 移入废纸篓可逆机制、POSIX `fts_open(FTS_PHYSICAL)` 零对象分配测算、`IOPOL_THROTTLE` 磁盘 I/O 礼让、Mach VM / `proc_pid_rusage` 原生采样）。

本次五方联合代码与体验评审，聚焦**提权安全最后一公里、并发与交互稳定性、架构可维护性、面向普通用户的认知减负与 macOS 原生视觉质感**四大方向，按 **P0 → P1 → P2** 分阶段落地修复与优化。

---

## 二、总览路线图

| 阶段 | 优先级 | 主题 | 核心涉及文件 | 预期里程碑 |
| :--- | :--- | :--- | :--- | :--- |
| **Phase 1** | **P0** | 安全防线与提权链路加固 | `AdminScriptRunner.swift`、`CleanerService.swift`、`UniversalBinaryScanner.swift`、`SelfTestRunner.swift` | 消除提权注入面、历史篡改提权风险与瘦身中途失败损包风险 |
| **Phase 2** | **P1** | 性能调优与高频交互体验修复 | `AppViewModel.swift`、`AppUninstallerView.swift`、`MemoryPressureMonitor.swift`、`CPUUsageMonitor.swift`、`MainWindowView.swift`、`MacAppCleanerApp.swift`、`DesignSystem.swift` | 消除卸载列表跳动误点、修复进程采样冗余、闭环废纸篓提示与悬浮 Toast |
| **Phase 3** | **P1/P2** | 架构解耦与标准测试工程化 | `Package.swift`、`AppViewModel.swift`、`SelfTestRunner.swift`、`Tests/` | 彻底拆解 71KB God Object、分离 126KB 测试夹具出 Release 二进制 |
| **Phase 4** | **P2** | 产品渐进式披露与原生 UI 降噪 | `MainWindowView.swift`、`MenuBarContentView.swift`、`SmartCareView.swift`、`DesignSystem.swift` | 上线标准/开发者模式、FDA 盲区可视化、应用一键重置、菜单栏与视觉降噪 |

---

## 三、分阶段详细设计与实施清单

### Phase 1（P0）：安全防线与提权链路加固

#### P0-1：`AdminScriptRunner` 提权参数安全编码与防注入加固
- **涉及文件**：`Sources/MacAppCleaner/Core/AdminScriptRunner.swift`
- **现状问题**：
  - `executeWithAdminPrivileges(shellCommand:)` 仅对 `\` 和 `"` 做字符串替换，未处理 `\n`、`\r`、`\0` 等控制字符；若待操作路径包含换行符，拼入 AppleScript `do shell script "..."` 字面量时可能导致语法破坏或边界逃逸。
  - 多项提权命令拼接为超长单行命令时，受 `ARG_MAX` 限制且难以隔离单条执行上下文。
- **改造方案**：
  1. 对传入的 `shellCommand` 优先采用 **UTF-8 Base64 编码**，在 AppleScript 中仅执行受控短指令（如通过 `/usr/bin/base64 -d` 管道交由 `/bin/sh` 执行），或写入 `0600` 权限且当前用户独占的临时脚本文件并在 `defer` 中清理，彻底消除 AppleScript 层面的引号/换行转义漏洞。
  2. 在入口层显式拒绝包含空字节 `\0` 的非法命令，并对调用结果增加统一错误码与诊断摘要提取。
- **验收标准**：
  - 含单引号、双引号、空格、中文、换行符的测试路径在沙盒干跑中不破坏命令边界；
  - `--self-test` 新增 `AdminScriptRunner` 编码/解码与非法输入拦截用例。

#### P0-2：`CleanerService.restoreEntriesFromTrash` 历史还原防篡改与防软链穿透
- **涉及文件**：`Sources/MacAppCleaner/Core/CleanerService.swift`、`Sources/MacAppCleaner/ViewModels/AppViewModel.swift`、`Sources/MacAppCleaner/Views/CleanupHistoryView.swift`
- **现状问题**：
  - `cleanup_history.json` 位于用户可写目录，若被低权限进程篡改，`restoreEntriesFromTrash` 仅校验了 `coreBlockedRestorePrefixes`，未复用 `SafetyGuard` 作用域白名单，也未校验 `srcStd`/`dstStd` 的符号链接解析路径。
  - 当目标前缀命中 `/Library/LaunchDaemons/` 等目录时，提权分支直接执行 `mv` 并 `chown -Rh 0:0`，存在借用户授权植入 Root 启动项的 TOCTOU / 提权面风险。
- **改造方案**：
  1. **源路径强校验**：校验 `srcURL` 非符号链接（`lstat` / `.isSymbolicLinkKey`），且 `srcURL.resolvingSymlinksInPath().path` 严格位于 `trashRootDir` 真实路径下。
  2. **目标路径强校验**：校验目标父目录解析软链后的真实路径不在系统禁区，且目标路径必须通过 `SafetyGuard.rejectionReason(for:)`（或显式合法用户文件恢复规则，如大文件/重复文件白名单）放行。
  3. **高危系统路径二次显式警示**：若待还原条目包含 `/Library/LaunchDaemons/`、`/Library/LaunchAgents/`、`/Library/PrivilegedHelperTools/`，在 UI 确认弹窗中标红高亮列出完整目标路径，提醒用户确认该系统级项目来源可信。
- **验收标准**：
  - 篡改 `originalPath` 指向 `/Library/LaunchDaemons/evil.plist` 且源为软链或不在白名单作用域的夹具，100% 被拦截；
  - 常规应用、缓存、大文件、架构瘦身备份的“一键放回原处”功能不受影响。

#### P0-3：`UniversalBinaryScanner` 提权瘦身单应用原子回滚与属主保留
- **涉及文件**：`Sources/MacAppCleaner/Core/UniversalBinaryScanner.swift`
- **现状问题**：
  - 提权分支（`privilegedPlans`）通过 `&&` 串联所有应用的 `mv -f`，若单款应用第 N 个二进制替换失败，前 N-1 个文件已被修改且无回滚机制，可能损坏 `.app`。
  - 提权分支固定执行 `/usr/sbin/chown 0:0`，抹除了原二进制真实的 `uid:gid` 属主信息。
  - 暂存目录 `stagingRoot` 未显式收紧目录权限为 `0700`。
- **改造方案**：
  1. 创建 `stagingRoot` 时显式设置 POSIX 权限 `0700`。
  2. 提取切片前通过 `lstat` 记录每个目标 Mach-O 的真实 `st_uid`、`st_gid` 与权限位。
  3. 提权脚本改为**按单款应用独立子事务块**执行：先校验备份完成，再逐文件原子替换并恢复原 `uid:gid`；若任一二进制替换失败，立即在脚本内执行回滚分支，从 `backupDestPath` 恢复原 `.app` 并标记该应用失败，同时不短路影响队列中其他应用。
- **验收标准**：
  - 模拟单应用多二进制中途替换失败的夹具，确认能自动恢复原包且不破坏队列中其他应用；
  - 替换后二进制属主与原文件保持一致。

---

### Phase 2（P1）：性能调优与高频交互体验修复

#### P1-1：卸载页防“列表跳动误点”与清理后增量状态更新
- **涉及文件**：`Sources/MacAppCleaner/ViewModels/AppViewModel.swift`、`Sources/MacAppCleaner/Views/AppUninstallerView.swift`
- **现状问题**：
  - `precomputeAllLeftoverSizes` 每 4 款应用写回一次 `installedApps`，触发 `rebuildDisplayedApps()` 反复全量重排，导致列表行实时上下跳动，用户点击极易误选。
  - 卸载/清理单次任务后调用全量 `loadInstalledApps()` / `runSystemJunkScan()`，带来不必要的全盘重扫与短暂空白等待。
- **改造方案**：
  1. 后台汇总关联残留期间，仅更新 `displayedApps` 中对应行的 `leftoverSizeBytes` 与底部进度数字，**锁定当前展示顺序不重排**；全部计算完成后，若当前排序为“总占用/残留量排序”，自动做一次平滑重排（或当用户正在滚动/悬停时在列表顶部给出「已算完残留，点击按最新总占用重排」轻按钮）。
  2. 清理成功后优先在内存中增量移除已成功移入废纸篓的条目并扣减汇总字节，避免整页重扫闪烁。

#### P1-2：菜单栏内存与 CPU 进程采样性能优化
- **涉及文件**：`Sources/MacAppCleaner/Core/MemoryPressureMonitor.swift`、`Sources/MacAppCleaner/Core/CPUUsageMonitor.swift`
- **现状问题**：
  - `proc_listallpids` 返回字节数未除以 `MemoryLayout<pid_t>.stride`，导致多遍历大量零值槽位。
  - 对每个非系统 PID 线性遍历 `candidates` 做 `hasPrefix`，复杂度 $O(P \times A)$；且内存与 CPU 打开面板时各自重复全量枚举 PID。
- **改造方案**：
  1. 精确计算有效 PID 数量：`Int(bytesWritten) / MemoryLayout<pid_t>.stride`。
  2. 按 `.app` 包路径首段或 Trie/字典索引优化前缀归属查找，将路径匹配降至近似 $O(1)$。
  3. 抽取共享的底层进程归属快照工具，菜单栏刷新时复用同一份进程列表，减少 `proc_pidpath` 系统调用次数。

#### P1-3：废纸篓空间闭环提示、悬浮 Toast 与侧边栏交互修正
- **涉及文件**：`Sources/MacAppCleaner/Views/MainWindowView.swift`、`Sources/MacAppCleaner/ViewModels/AppViewModel.swift`、`Sources/MacAppCleaner/Views/SmartCareView.swift`
- **改造方案**：
  1. **废纸篓空间闭环文案**：在清理完成 Toast 与 `SmartCareView` 清理后卡片中明确提示「已安全移入废纸篓（释放 XX），确认软件运行正常后清空废纸篓即可真正腾出磁盘空间」，附带「前往废纸篓核对」与「清理审计日志」快捷按钮。
  2. **悬浮 Overlay Toast**：将 `CleanupStatusToast` 从主区底部流式布局迁至右上/右下角悬浮 Overlay，支持最多 2 行完整展示错误/跳过原因，彻底消除弹出时顶起 `StickyActionFooter` 导致的整屏跳动。
  3. **侧边栏交互修正**：`SidebarHubGroupBlock` 点击已展开的父级分组时不再轮播跳到下一个子页，保持当前选中态或平滑收起，消除反直觉跳转。

#### P1-4：事件监听生命周期清理与轻量悬停状态优化
- **涉及文件**：`Sources/MacAppCleaner/MacAppCleanerApp.swift`、`Sources/MacAppCleaner/Views/DesignSystem.swift`
- **改造方案**：
  1. `AppDelegate` 增加 `applicationWillTerminate` 移除 `localMouseMonitor`，并将 `configureCleanWindowChrome(win)` 从每次 `leftMouseDown` 移至窗口初始化/重开阶段按需调用。
  2. 验证当前工具链对 SwiftUI 原生 `@State` 的编译兼容性，逐步将 `DesignSystem.swift` 中高频视图（列表项、按钮、胶囊）的 `@StateObject private var hover = HoverStateBox()` 替换为原生 `@State` 或轻量修饰器，降低堆分配与 Combine 订阅开销。

---

### Phase 3（P1/P2）：架构解耦与标准测试工程化

#### P1-5：彻底拆解 `AppViewModel` 并引入统一清理协调器
- **涉及文件**：`Sources/MacAppCleaner/ViewModels/`
- **改造方案**：
  1. 沿 `SpaceLensStore` / `DevCleanerStore` / `SystemToolboxStore` 模式，继续抽离 `UninstallerStore`、`SmartCareStore`、`JunkAndOrphanStore`、`LargeDuplicateStore`、`UniversalThinningStore`、`HistoryAndIgnoreStore`。
  2. `AppViewModel` 瘦身为轻量化根路由与协调器（`CleanupCoordinator`），统一广播清理完成事件、刷新历史记录与磁盘容量，消除多处手动回调闭包与 `AppViewModel.shared` 隐式强耦合。
  3. 在确认工具链支持的前提下，评估新拆分 Store 逐步迁移至 macOS 14 `@Observable`。

#### P1-6：分离 `SelfTestRunner`（126 KB）为 GUI 只读审计 + 标准 `XCTest` Target
- **涉及文件**：`Package.swift`、`Sources/MacAppCleaner/Core/SelfTestRunner.swift`、`Tests/MacAppCleanerTests/`
- **改造方案**：
  1. 保留轻量只读的 `SafetyAuditService` 在主 App 内，支撑「安全边界自检」页面的实时规则验证与自定义路径干跑。
  2. 将临时目录夹具、合成 Mach-O、Ollama/Cursor/Simulator 端到端回归测试迁移至 `Package.swift` 的标准 `.testTarget(name: "MacAppCleanerTests")`，并保留 `--self-test` 仅跑轻量生产安全门禁（或在 Debug 构建运行全量），显著缩减 Release 二进制体积。

---

### Phase 4（P2）：产品渐进式披露与 macOS 原生 UI 降噪

#### P2-1：「标准模式 / 开发者与极客模式」渐进式披露
- **涉及文件**：`Sources/MacAppCleaner/Views/MainWindowView.swift`、`Sources/MacAppCleaner/Core/LoginItemManager.swift`（或新设 `AppPreferencesStore.swift`）
- **改造方案**：
  - 默认「标准模式」呈现 5 大面向普通用户的直觉入口：一键安全体检、应用连根卸载、磁盘空间透视、大文件与重复去重、实用急救箱与守护日志。
  - 自动探测本机是否存在 Xcode / Docker / Cursor / Ollama / Homebrew（或由用户在侧边栏底部/设置一键开启「开发者与极客模式」），解锁开发者专清、应用架构瘦身、后台服务与 `.pkg` 收据。

#### P2-2：高口碑差异化体验补齐
- **FDA 权限盲区可视化**：未开启完全磁盘访问权限时，在「一键体检」与「应用卸载」页明确标注受限的沙盒容器数量（如 `~/Library/Containers` 受限项），用具体收益引导授权。
- **应用一键重置（Reset App）**：在应用卸载页「勾选策略」中新增「保留本体·仅重置异常配置与缓存」，解决软件闪退/卡死时无需重装即可恢复出厂的高频场景。
- **累计安全释放空间战绩**：基于 `cleanup_history.json` 聚合统计历史累计安全释放体积与零误删记录，在首页温和呈现正反馈。

#### P2-3：视觉层级降噪与菜单栏原生质感升级
- **字号阶梯收敛**：全站中文辅助说明字号底线提升至 `11pt`（正文 `12.5pt–13pt`，数字角标最低 `10pt`），改善外接非 Retina 屏清晰度。
- **胶囊标签克制化**：单张卡片最多保留 1 个高饱和语义 `StatusTagPill`，其余元信息改用 `·` 分隔的次级纯文本。
- **菜单栏轻量化与原生材质**：收束 `MenuBarContentView` 动态高度层级，减少高度剧烈跳动；在左侧导航栏与菜单栏弹窗背景适度引入 macOS 原生 `.ultraThinMaterial` 层次。

---

## 四、验证与提交规范

1. **每次代码改动后必跑门禁**：
   - 编译验证：`swift build`
   - 安全边界与夹具回归：`.build/debug/MacAppCleaner --self-test`（Phase 3 拆分后补充 `swift test`）
   - 若涉及打包脚本或发布产物：`bash scripts/build_app.sh`
2. **Pre-commit 代码审查**：
   - 每个 Phase 提交前逐项核查 `git diff` 的控制流、边界条件、软链/权限安全、主线程阻塞与状态一致性。
3. **Commit 规范**：
   - 采用 Conventional Commits + 简体中文摘要，按子任务原子提交，例如：
     - `fix(security): 加固提权脚本参数编码与历史还原路径校验`
     - `fix(thinning): 补齐架构瘦身提权分支单应用回滚与属主保留`
     - `perf(uninstaller): 冻结后台残留汇总期间列表排序防误点`
     - `feat(ui): 优化悬浮状态提示与废纸篓空间释放闭环引导`
