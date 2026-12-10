# MacAppCleaner UI/UX 体验升级方案

> **评审角色**：资深高级产品经理 × 资深 UI 设计师  
> **基准版本**：`main @ 819d5e5`（已完成安全加固、性能调优、领域 Store 解耦与 Phase 4 渐进式披露）  
> **目标**：在不破坏 macOS 原生质感与安全底线的前提下，消除高频清理场景中的交互摩擦、视觉警报疲劳与信息截断，建立清晰的风险分层视觉语言与「零摩擦操作 + 瞬时可逆」的信任闭环。

---

## 一、深度剖析与核心痛点诊断

| 维度 | 现状问题 | 代码定位 | 用户体感影响 |
| :--- | :--- | :--- | :--- |
| **1. 行动按钮风险语义失真** | `StickyActionFooter` 硬编码 `BrandPrimaryButtonStyle(isDestructive: true)` 与 `trash.fill` 图标，导致 100% 零风险的「一键安全清理」与「仅重置应用配置」也呈现破坏性警示红 | `DesignSystem.swift` (`StickyActionFooter`)、`SmartCareView.swift`、`AppUninstallerView.swift`、`SystemJunkCleanerView.swift` | 红色按钮制造不必要的焦虑感，稀释了真正高危删除（如卸载 App 本体、删除安装包）的视觉警示权重 |
| **2. 底部安全提示截断** | `StickyActionFooter` 的 `safetyHint` 使用 `.lineLimit(1)` + `.truncationMode(.tail)`，而 `SmartCareView` 传入了 46 字长文案 | `DesignSystem.swift`、`SmartCareView.swift` | 最具安全感的「一键放回原处」被截断在 `...` 之后，削弱核心信任背书 |
| **3. 列表勾选热区过窄** | `SmartCareBucketRowCard`、`LeftoverRowView`、`SystemJunkRowView` 仅靠左上角 24×24pt 的 `CheckToggleBox` 响应勾选，整行主体点击无反馈 | `SmartCareView.swift`、`AppUninstallerView.swift`、`SystemJunkCleanerView.swift` | 桌面端鼠标需要精准瞄准小复选框，连续筛选 10+ 项残留文件时操作疲劳明显 |
| **4. 零风险清理仍被弹窗打断，缺少事后一键撤销** | `SmartCareView` 的纯缓存清理全部可移入废纸篓原位还原，但仍弹出 `.confirmationDialog` 打断主路径；清理完成后的 `CleanupStatusToast` 仅有「打开废纸篓」「审计日志」，缺少直接「一键撤销」 | `SmartCareView.swift`、`MainWindowView.swift` (`CleanupStatusToast`)、`AppViewModel.swift` (`StatusBanner`) | 事前过度打断、事后补救链路长；应转向 macOS 现代交互范式：**安全操作零摩擦直达 + 瞬时 Undo 兜底** |
| **5. 菜单栏信息密度偏高** | `MenuBarContentView`（358pt 宽）在内存与 CPU 均处于正常状态时仍默认展开 Top 3 进程明细 | `MenuBarContentView.swift` | 轻度查看系统状态的场景下弹出面板偏长，核心状态指标被次级进程列表稀释 |
| **6. 键盘流与动效细节** | 列表缺少 `↑/↓` 键切换与 `Space` QuickLook 预览；空间释放数字跳变生硬 | `AppUninstallerView.swift`、`SmartCareView.swift` | 资深 Mac 用户的高效键盘操作习惯尚未完全闭环 |

---

## 二、核心设计原则

1. **风险分级色彩契约（Risk-Tiered Action Hierarchy）**
   - **安全级（品牌靛蓝 + `sparkles`）**：纯可逆缓存清理（智能体检）、仅重置应用偏好与缓存、不含安装包的系统垃圾清理。
   - **警示级（语义深红 + `trash.fill`）**：完整卸载应用本体、包含用户下载安装包（`.dmg/.pkg`）的清理、大文件/重复文件移除等需要二次确认的高影响操作。
2. **整行命中与独立操作隔离（Full-Row Hit Target）**
   - 勾选类列表行默认支持**整行主体点击切换选中态**并叠加微妙悬停态（`.interactiveHover()`），右侧辅助按钮（「明细」「在 Finder 中显示」「忽略」）保持独立命中区不冒泡。
3. **事前减压、事后兜底（Zero-Friction + Instant Undo）**
   - 100% 安全可逆的「智能体检」清理取消阻塞确认弹窗，点击即执行；
   - 清理完成后在 `CleanupStatusToast` 中直接提供**「一键撤销」**按钮，直接调用 `CleanupHistoryStore.restoreEntireHistoryBatch(recordID:)` 将当次批次全部原位放回。
4. **单行极简微文案（Micro-Copy Discipline）**
   - `StickyActionFooter.safetyHint` 控制在 **18 字以内**，确保在最小窗口宽度下完整展示核心安全承诺（例如：`仅移入废纸篓 · 随时可原位还原`）。

---

## 三、分期实施路线图

### Phase P0（本次立即落地）：高频清理核心闭环与交互去摩擦

| 编号 | 改造项 | 涉及文件 | 验收标准 |
| :--- | :--- | :--- | :--- |
| **P0-1** | `StickyActionFooter` 支持风险分级样式与图标 | `Sources/MacAppCleaner/Views/DesignSystem.swift` | 新增 `isDestructive: Bool = true` 与 `buttonIcon: String = "trash.fill"` 参数，默认兼容全部现有调用方 |
| **P0-2** | 底部安全提示微文案精简化 | `SmartCareView.swift`、`AppUninstallerView.swift`、`SystemJunkCleanerView.swift` | 所有高频清理页 `safetyHint` ≤ 18 字，在标准窗口宽度下无尾部省略号截断 |
| **P0-3** | 三大核心列表整行点击勾选 + 悬停反馈 | `SmartCareView.swift` (`SmartCareBucketRowCard`)、`AppUninstallerView.swift` (`LeftoverRowView`)、`SystemJunkCleanerView.swift` (`SystemJunkRowView`) | 点击行主体任意空白处即可切换勾选，悬停有柔和背景反馈；右侧明细/Finder/忽略按钮独立响应不误触 |
| **P0-4** | 智能体检零摩擦直达 + Toast「一键撤销」闭环 | `AppViewModel.swift`、`MainWindowView.swift`、`SmartCareView.swift` | `StatusBanner` 携带 `undoRecordID: UUID?`；`SmartCareView` 点击即清理不再弹出确认框；清理完成后 Toast 显示「一键撤销」，点击后批量原位还原并自动刷新视图 |
| **P0-5** | 风险分级按钮接入与数字平滑过渡 | `SmartCareView.swift`、`AppUninstallerView.swift`、`SystemJunkCleanerView.swift` | 智能体检与仅重置模式使用品牌靛蓝 + `sparkles`；完整卸载与含安装包清理维持深红 + `trash.fill`；智能体检 Hero 空间数字启用 `.contentTransition(.numericText())` |

### Phase P1（下一迭代）：菜单栏减负与扫描阶段反馈
- **`MenuBarContentView` 压力感知折叠**：内存与 CPU 均为 `.normal` 时默认折叠 Top 3 进程明细，点击卡片标题或压力达到 `.elevated/.critical` 时自动展开。
- **扫描阶段微反馈**：在 `SmartCareView` 与 `SystemJunkCleanerView` 扫描中展示清晰的阶段提示与平滑数字过渡。

### Phase P2（增强体验 · 已完成）：macOS 原生键盘流
- **`AppUninstallerView` 键盘导航**：支持 `↑/↓` 切换应用列表、`Space` 唤起 macOS 原生 QuickLook 预览应用包。

### Phase P3（交互反馈闭环与菜单栏精雕）：消除静默操作与状态割裂

| 编号 | 改造项 | 涉及文件 | 验收标准 |
| :--- | :--- | :--- | :--- |
| **P3-1** | 状态感知策略胶囊 `SelectionPresetChip` + 空选态自动禁用 | `DesignSystem.swift`、`SystemJunkCleanerView.swift`、`AppUninstallerView.swift`、`UniversalThinningView.swift`、`GlobalDevCachesSubView.swift` | 已命中的勾选策略显示品牌激活态与实心对勾；再次点击已生效策略触发脉冲确认而非静默；0 勾选时「取消全选/全部取消」自动置灰；日常垃圾页点「推荐勾选」若当前筛选隐藏了推荐项则自动切回「全部类别」 |
| **P3-2** | 菜单栏弹出面板 5 项体验精雕 | `MenuBarComponents.swift`、`MenuBarContentView.swift` | 顶栏胶囊聚合磁盘 × 内存 × CPU 三维最高风险；手动刷新带 360° 旋转与「刚刚已刷新」微提示；内存/CPU 折叠态分 Tab 独立存储且抽屉条槽位化；数值平滑过渡；底部明确为「退出驻留」防误触 |

---

## 四、验证与质量门禁

每次代码落地必须通过以下三重验证，且零新增编译警告：
1. **单元测试**：`swift test --disable-sandbox --scratch-path /tmp/macappcleaner-build` 全部通过（覆盖 `StatusBanner` 撤销批次绑定与既有领域 Store 断言）。
2. **Debug 自检**：`swift build --disable-sandbox --scratch-path /tmp/macappcleaner-build` 并运行 `--self-test` 全部通过。
3. **Release 自检**：`swift build -c release --disable-sandbox --scratch-path /tmp/macappcleaner-build` 并运行 `--self-test` 全部通过。
