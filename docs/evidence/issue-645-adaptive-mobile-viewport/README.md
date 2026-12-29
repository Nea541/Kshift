---
slug: /evidence/issue-645-adaptive-mobile-viewport
title: Issue #645 — iOS 原生移动壳层与桌面缩窗移动到标准移动视口
type: evidence
status: review
updated: "2026-12-29"
owner: "@wyz541"
keywords:
  - Adaptive Layout
  - Responsive
  - macOS
  - iOS
  - Mobile Shell
  - TickTick Reference
  - Apple HIG
  - State Preservation
description: 移动模式不再复用桌面投影壳层，改为独立 iOS 导航层级、页面工具栏与底部四 Tab 的悬浮 Liquid Glass 胶囊、无底板单行项目身份（彩色图标 + 名称 + chevron）、原生 grouped 行、键盘上方移动任务编辑工具栏、sheet 流程与单入口创建；桌面缩窗继续锁定 402pt 标准视口并保留路由状态。
---

# Issue #645 — iOS 原生移动壳层与桌面缩窗移动到标准移动视口

## 结论

PASS（源码合同、全量 Swift tests、视觉夹具、macOS / iOS Debug build、R0、真实 macOS 窗口断点走查与外部 AX audit 均已通过；等待用户 UX 终验、PR 合并与清理批准）。

本轮返工针对上一版“把桌面壳层缩小后的移动端投影”做完整重构：mobile 现在是独立 iOS 壳层，与 desktop 只复用 `WorkspaceModel` / `AppModel` / `ProjectTabSession` / `WorkListSession` 和数据投影，不复制业务状态机。

### 2026-12-29 追加迭代 — 移动任务编辑键盘工具栏与 Liquid Glass 悬浮 Tab Bar

- **底部导航**：从全宽 `.bar` Tab Bar 改为 iOS 26 风格紧凑悬浮 Liquid Glass 胶囊（`GlassEffectContainer` + 原生 `.glassEffect(.regular.interactive(), in: Capsule())`，最大 348pt、水平 20pt 边距、底部 8pt 间距、56pt 高、系统 accent 内胶囊选中态；开启 Reduce Transparency 时回退系统实底 + 高对比边框）。
- **移动任务编辑**：`TaskEditorView` 在 mobile 下不再直接使用桌面 `Form` + 静态内嵌 Markdown 工具条，改为独立单栈移动编辑面：标题 / Markdown 描述一级输入卡 + 属性 / 日程 second-level grouped 菜单卡。
- **键盘上方 toolbar**：通过 `.safeAreaInset(edge: .bottom)` 在键盘上方（macOS 缩窗无键盘时位于 sheet 底部）显示上下文输入工具栏：
  - 标题聚焦：优先级 / 状态 / 日程 / 负责人一级快捷菜单 + `…` 二级菜单（重复 / 行程时间 / 提醒 / 简约 ↔ 详情 / 收起键盘）。
  - 描述聚焦：一级 Markdown 格式（B / I / 待办 / 无序 / 有序 / 标题）+ `…` 二级菜单（删除线 / 行内代码 / 有序待办 / 引用 / 链接 / 实时预览 ↔ 源码）；命令通过现有 Live Preview 编辑引擎实际执行，活动格式同步回高亮。
- **Popup 收敛**：`TaskEditorPopoverModifier` 在 mobile 自动改为 `.sheet`；`PeopleSchedule` / `PeopleScheduleCalendarView` 的直连 anchored popover 全部迁移到该共享 modifier，保证移动端所有任务编辑入口进入移动编辑面。
- **属性密度**：保留用户此前要求的优先级/状态平铺选择器与重复/行程/提醒一行紧凑菜单；mobile 日程卡开始/结束标签改为顶部基线对齐，菜单目标保持 44pt。

### 2026-12-29 追加迭代 — 顶部 Navigation Bar 与页面顶部工具栏 Liquid Glass 胶囊

- **共享材质**：新增 `Sources/KshiftUI/Mobile/MobileGlassChrome.swift` 的 `MobileGlassCapsule` / `MobileGlassActionGroup` / `MobileGlassToolbar`，inline search、utility 完成栏、Calendar/PeopleSchedule 日期工具栏、Board 状态工具栏、紧凑导航操作组与底部 Tab Bar 共用同一原生 Liquid Glass 胶囊（`GlassEffectContainer` + `.glassEffect(.regular.interactive(), in: Capsule())`，带轻量内描边与投影；Reduce Transparency 回退系统实底 + 高对比边框）。
- **顶部 Navigation Bar**：去掉全宽 `.bar` 与底部分隔线，也不再生成包裹项目标题的整行胶囊；左侧唯一 Workflow/Project 上下文直接显示在页面底色上（无底板、无描边、无胶囊外壳），右侧仅搜索与一个 Overflow 共同收进 44pt 高的紧凑 `MobileGlassActionGroup`。macOS 缩窗中不再使用 72pt 横向占位。搜索激活时替换为同尺寸的 inline search capsule（搜索图标、输入框、clear、取消）；utility surface 完成栏继续使用居中标题的悬浮胶囊。
- **页面顶部工具栏**：Calendar 与 PeopleSchedule 的日期范围/步进/今天/presentation Menu 收进同一悬浮 Liquid Glass 胶囊，移除顶部横向分隔条；日期标题使用 footnote 字号并缩放，presentation Menu 使用固定宽度避免“时间轴”被截断。Board 顶部状态切换改为同一胶囊内的四等分 Liquid Glass segmented control，保持 44pt 热区、系统 accent 选中态与 `.isSelected` AX 语义，不再嵌套灰色不透明 segmented 底板。
- **空间对齐**：顶部胶囊从页面左右 12pt 起算，与页面内容区和底部 Tab Bar 共用同一视觉边线；内容区仍保持 grouped 系统底板，不新增卡片内玻璃层。

### 2026-12-29 追加打磨 — 顶部 Navigation Bar 项目身份去胶囊化

- **问题**：上一版顶部使用整行 Liquid Glass 胶囊同时包裹项目身份、搜索和 Overflow；左侧项目因此像被一个大按钮吞住，标题与操作层级扁平。
- **重构**：`standardNavigationBar` 改为透明行布局，左侧 `contextButton` 直接呈现色点、项目名、工作区/个人空间次级文案与 chevron；只有右侧搜索与 Overflow 位于 `MobileGlassActionGroup` 的紧凑 Liquid Glass 胶囊中。
- **层级**：项目标题提升到原生 `headline` semibold，操作图标统一为 17pt semibold；`MobileGlassActionGroup` 默认 44pt 高、内容贴合宽度、不占满行，并与右侧 12pt 页面边距对齐。项目上下文仍保留 44pt 最小热区与完整 AX label，但无任何视觉按钮底板。
- **Spec**：`UI-MOB-002` 与 `QA-UI-043` 明确“项目身份不得被胶囊/按钮底板包裹；仅右侧搜索 + Overflow 使用紧凑 Liquid Glass 操作胶囊”，防止后续回退到整行胶囊。

### 2026-12-29 追加打磨 — 顶部项目身份升级为单行图标 + 名称

- **目标形态**：对齐参考图，左侧不再使用色点 + 两行 subtitle，而是一个彩色圆角方形项目图标 + 项目/工作区名 + chevron 的单行身份；顶部不再出现“个人空间 / 选择项目”等第二行视觉文案，工作区语义保留在 AX label / hint 中。
- **图标**：新增 `contextIdentityIcon`（28pt 连续圆角方形、白色 SF Symbol、AX hidden）；打开项目时使用项目色与 `square.stack.3d.up.fill`，个人工作区聚合/启动器使用工作区色与 `person.fill`，团队工作区使用 `building.2.fill`。
- **紧凑对齐**：标准顶部行由 52pt 收紧到 44pt，与右侧 44pt `MobileGlassActionGroup` 同高；标题保持 `headline`，chevron 使用 secondary `caption2`；右侧搜索/Overflow 胶囊和页面顶部工具栏不变。
- **回归保护**：源码测试禁止 `contextButton` 内重新出现 `VStack`、`Circle()` 或 `Text(contextSecondaryTitle)`，并要求 `contextIdentityIcon`、`contextIdentityColorHex`、`contextIdentitySymbol` 与项目图标符号存在。

## Before / After

### Before — 上一版移动端投影

- 桌面 `ProjectTabBar`、Workspace/Project 双 Switcher、视图 Popover、日期胶囊、SummaryStrip 与多排玻璃控件同时存在，移动端视觉与交互像“缩小的 Web 桌面”。
- 上一版移动端截图为 [before-ios-shell-refactor-402.png](screenshots/before-ios-shell-refactor-402.png)，更早一版的 SummaryStrip/五项视图切换投影为 [before-mobile-pass1-402.png](screenshots/before-mobile-pass1-402.png)。
- 本轮追加迭代 Before：全宽底栏为 [before-liquid-glass-tabbar-402.png](screenshots/before-liquid-glass-tabbar-402.png)；桌面式任务编辑表单与内嵌静态 Markdown 工具条为 [before-mobile-keyboard-toolbar-editor-402.png](screenshots/before-mobile-keyboard-toolbar-editor-402.png)。
- 顶部胶囊 Before：全宽 `.bar` 顶栏与普通页内工具栏为 [待办](screenshots/before-top-bar-worklist-402.png)、[看板](screenshots/before-top-bar-board-402.png)、[日历](screenshots/before-top-bar-calendar-402.png)、[人员排期](screenshots/before-top-bar-people-schedule-402.png)、[搜索](screenshots/before-top-bar-search-402.png)。
- 顶部项目被整行胶囊包裹的上一版：[before-topbar-project-capsule-402.png](screenshots/before-topbar-project-capsule-402.png)。
- 本轮图标化前（色点 + 两行 subtitle）：[before-topbar-dot-subtitle-402.png](screenshots/before-topbar-dot-subtitle-402.png)。

### After — 独立 iOS 壳层（真实 macOS Debug App 缩窗）

- 移动项目启动器（单行工作区图标 + 名称 + chevron，无 subtitle）：[real-mobile-launcher-402.png](screenshots/real-mobile-launcher-402.png)
- 看板（单行项目图标身份 + 顶部 Liquid Glass 状态胶囊 + inset grouped 行）：[real-mobile-board-402.png](screenshots/real-mobile-board-402.png)
- 待办（28pt 彩色项目图标 + 单行项目名 + chevron + 右侧紧凑 Liquid Glass 操作胶囊 + TickTick 式分组）：[real-mobile-worklist-402.png](screenshots/real-mobile-worklist-402.png)
- 日历周视图（顶部 Liquid Glass 日期工具栏 + 固定时辰 gutter）：[real-mobile-calendar-402.png](screenshots/real-mobile-calendar-402.png)
- 日历五模式验证：[日](screenshots/real-mobile-calendar-day-402.png)、[三日](screenshots/real-mobile-calendar-three-day-402.png)、[周](screenshots/real-mobile-calendar-402.png)、[月](screenshots/real-mobile-calendar-month-402.png)、[列表](screenshots/real-mobile-calendar-list-402.png)
- 人员排期（Liquid Glass 单日期工具栏 + 7 日日期条 + 单列人员分组）：[real-mobile-people-schedule-402.png](screenshots/real-mobile-people-schedule-402.png)
- 顶部 inline search Liquid Glass 胶囊：[real-mobile-search-402.png](screenshots/real-mobile-search-402.png)
- 移动任务编辑 sheet（标题聚焦时的键盘上方一级快捷菜单 + 二级 `…`）：[real-mobile-task-editor-402.png](screenshots/real-mobile-task-editor-402.png)
- 描述聚焦时的 Markdown 键盘工具栏 + 二级菜单：[real-mobile-task-editor-markdown-402.png](screenshots/real-mobile-task-editor-markdown-402.png)
- 任务详情 sheet（已有任务显示更多菜单与详情编辑）：[real-mobile-task-detail-402.png](screenshots/real-mobile-task-detail-402.png)
- 筛选与排序 sheet：[real-mobile-filter-sheet-402.png](screenshots/real-mobile-filter-sheet-402.png)
- 工作区与项目上下文 sheet：[real-mobile-context-sheet-402.png](screenshots/real-mobile-context-sheet-402.png)
- 个人设置 sheet：[real-mobile-settings-402.png](screenshots/real-mobile-settings-402.png)
- 管理工作区 sheet：[real-mobile-workspace-management-402.png](screenshots/real-mobile-workspace-management-402.png)
- 新建工作区 sheet：[real-mobile-new-workspace-402.png](screenshots/real-mobile-new-workspace-402.png)
- 桌面 1180 宽窗回归对照：[real-desktop-board-1180.png](screenshots/real-desktop-board-1180.png)

### After — 共享视觉夹具（Light / Dark / Accessibility 3）

- 桌面 / 边界： [1180 Light](screenshots/visual-1180-light.png)、[768 Light](screenshots/visual-768-light.png)、[800 回桌面 Light](screenshots/visual-800-light.png)
- Board： [Light](screenshots/visual-402-light.png)、[Dark](screenshots/visual-402-dark.png)、[Accessibility 3](screenshots/visual-402-accessibility3.png)
- Work List： [Light](screenshots/visual-402-worklist.png)、[Dark](screenshots/visual-402-worklist-dark.png)、[Accessibility 3](screenshots/visual-402-worklist-accessibility3.png)
- Calendar： [Light](screenshots/visual-402-calendar.png)、[Dark](screenshots/visual-402-calendar-dark.png)、[Accessibility 3](screenshots/visual-402-calendar-accessibility3.png)
- People Schedule： [Light](screenshots/visual-402-people-schedule.png)、[Dark](screenshots/visual-402-people-schedule-dark.png)、[Accessibility 3](screenshots/visual-402-people-schedule-accessibility3.png)
- Settings / Management： [Settings](screenshots/visual-402-settings.png)、[Workspace Management](screenshots/visual-402-workspace-management.png)
- Mobile Task Editor： [简约 + 键盘工具栏](screenshots/visual-402-task-editor.png)、[详情 + 大 Markdown 区](screenshots/visual-402-task-editor-detail.png)

## 本轮实现摘要

- `Sources/KshiftUI/Mobile/MobileShellView.swift`
  - mobile 根视图与 `KshiftRootView` 的 `.mobile` 分支直接切换到独立 `MobileShellView`，不再渲染 `ProjectTabBar`、`MacWorkspaceShell`、桌面 window toolbar、`NavigationSplitView` 或 `SummaryStrip`。
  - 顶部单一 Navigation Bar：左侧唯一 Workspace/Project 上下文为无底板单行身份（28pt 彩色圆角方形 `contextIdentityIcon` + 项目/工作区名 + chevron，无第二行 subtitle）；打开项目时使用项目色与 `square.stack.3d.up.fill`，工作区上下文使用工作区色与 `person.fill` / `building.2.fill`；右侧仅搜索与一个 Overflow Menu，共同收进紧凑 `MobileGlassActionGroup`；不渲染全宽 `.bar` 或硬分隔线。
  - 底部固定四 Tab：待办 / 日历 / 看板 / 排期，唯一承载 `PlannerViewMode` 页面级切换；无项目时隐藏 Tab Bar 并显示移动项目列表。
  - 搜索为顶部 inline 模式：使用同几何的 `MobileGlassCapsule` 包裹 magnifyingglass、输入框、clear、取消；筛选/排序、刷新、操作指南、设置、管理工作区全部进入 Overflow 或上下文 sheet。
  - 使用单一 `.sheet(item:)` 路由承载上下文、筛选、设置、管理工作区、操作指南、新建工作区、任务编辑与任务详情，避免多 sheet 竞态。
  - 底部四 Tab 与顶部/页面工具栏共用 `MobileGlassCapsule` 的 `GlassEffectContainer` + 原生 `.glassEffect(.regular.interactive(), in: Capsule())`；底部 348pt 居中悬浮，顶部与工具栏水平 12pt 边距；FAB 抬高到胶囊上方；单一主创建入口为底部 FAB。
  - 任务编辑器与详情使用移动 modal sheet，不再出现桌面 anchored popover 作为主编辑器；`MobileModelChangeObserver` 保证 AppModel 的搜索、编辑器、冲突与删除状态及时驱动移动壳层。
- `Sources/KshiftUI/Mobile/MobileGlassChrome.swift`
  - 新增共享 Liquid Glass 胶囊材质、紧凑导航操作组 `MobileGlassActionGroup`（44pt 高、内容贴合宽度、`fillsWidth: false`）与页面工具栏容器；统一顶部操作胶囊、inline search、utility 完成栏、Calendar/Schedule/Board 顶部工具栏和底部 Tab Bar 的材质、内描边、阴影与 Reduce Transparency 回退。
- `Sources/KshiftUI/Mobile/MobileComponents.swift`
  - 新增 `MobileInsetSection`（12pt grouped 基线 + 0.5pt inset 分隔线）、`MobileInsetDivider`、`MobileTaskRow`、`MobileFloatingAddButton`、`MobileRangeDatePickerButton`。
  - 任务行使用 56pt 最小高度、44pt 状态/热区、3pt 优先级条、系统状态 SF Symbol、标题 16pt medium、元数据 13pt footnote；没有重复状态胶囊或优先级胶囊。
  - 任务行支持点击详情、直接完成状态切换、长按 context menu，并在 Board 提供显式 trailing ellipsis；全部高频目标对齐 44pt 基线。
- `Sources/KshiftUI/Mobile/MobileTaskListView.swift`
  - TickTick 式分组任务流；不再渲染桌面 WorkList 宽表、矩阵、视图 picker 或重复工具条。
- `Sources/KshiftUI/Mobile/MobileBoardView.swift`
  - 顶部 `MobileGlassToolbar` 内四等分状态 segmented（待处理 / 进行中 / 受阻 / 已完成）+ inset grouped 任务行；保持 44pt 热区、系统 accent 选中态与 `.isSelected` 语义，在 402pt 宽度不并排挤压多列。
- `Sources/KshiftUI/Mobile/MobilePeopleScheduleView.swift`
  - 单行日期导航改为 `MobileGlassToolbar` 悬浮 Liquid Glass 胶囊（范围日期 Popover 触发器、上/下周期、今天、固定宽度 presentation Menu）与 7 日日期条；工具栏下方不再使用全宽 `.bar` 或横向分隔条。
  - presentation Menu 内收敛排期形式与周/月周期，移除独立周期行；下方为单列人员分组与统一任务行。
  - 移动 presentation 为 calendar-style 时复用 `PeopleScheduleCalendarContentView(showsContextHeader: false)`，不再重复 context header。
- `Sources/KshiftUI/Mobile/MobileCalendarView.swift`、`CalendarPresentation.swift`、`CalendarTimelineView.swift`
  - Calendar mobile 顶部仅一套 `MobileGlassToolbar` 紧凑日期导航与 presentation Menu，保留固定时间 gutter；日期导航与内容之间不再绘制横向分隔条。
  - compact week 列宽由 128pt 调整为 96pt（小屏可见选中日与三天完整列），compact three-day 取消强制超宽；导航与 menu 保持 44pt 热区，menu 生成唯一 AX 元素。
  - mobile `.list` 模式使用 `mobileAgendaList`：按未来 14 天分组，复用 `MobileInsetSection` 与 `MobileTaskRow`，不再退回桌面列表的状态/优先级文本标签；日 / 三日 / 周 / 月 / 列表五模式在 402pt 下均有外部截图与 AX 验证。
- `Sources/KshiftUI/TaskEditorView.swift`
  - `isCompactWidth` 同时识别 `.kshiftAdaptiveLayoutMode == .mobile`，在 macOS 缩窗 mobile 中也能进入 mobile sheet 表单。
  - `mobileSheetBody` 使用自定义 `mobileEditorNavigationBar`（Cancel / 标题 / ellipsis / Save）与宽度 402pt 约束；简约 / 详情模式、Markdown Live Preview、优先级/状态分段、日期/全天/时间/提醒/重复/行程全部沿用原有业务表单，不复制状态机。
- `Sources/KshiftUI/TaskEditorView.swift` / `Sources/KshiftUI/Markdown/MarkdownEditorView.swift`
  - 新增移动单栈编辑面 `mobileEditorContent`（`MobileInsetSection` 输入卡 + 属性卡 + 日程卡）与 `safeAreaInset` 键盘工具栏；标题/描述聚焦自动切换上下文工具栏。
  - `MarkdownEditorView` 增加外部格式化命令/活动格式/焦点回调，支持键盘工具栏的真实 Markdown 命令与 Live Preview / 源码二级菜单；桌面静态工具条不在 mobile 重复出现。
  - `TaskEditorPopoverModifier` 在 mobile 分支转为 `.sheet`，所有日历/排期/看板入口共享同一个移动编辑面；日程开始/结束标签与数值采用顶部基线对齐。
- `Sources/KshiftUI/FilterPopover.swift`
  - 新增 `adaptsToSheet` 模式：sheet 场景填充宽度、44pt chip 与 44pt reset/完成按钮、系统背景；保留桌面 Popover 原尺寸与交互。
  - 以 `.accessibilityElement(children: .contain)` 隔离容器标识，避免 `filter-popover` 传播到所有子节点造成 AX duplicate。
- `Sources/KshiftUI/Workspace/ProjectLauncherView.swift`
  - 增加 `showsWorkspaceSwitcher` 参数；MobileShell 中关闭重复 Workspace Switcher，移动启动器只保留项目列表入口。
- `docs/specs/ui.md`
  - 已先更新 `UI-MOB-002` / `UI-MOB-004` / `UI-MOB-005` / `UI-MOB-006` 与 `QA-UI-043`，将顶部 Navigation Bar、inline search、utility 完成栏、页面顶部工具栏的悬浮 Liquid Glass 胶囊、Board 状态分段与防截断要求写入 Active Spec 合同。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 全量 Swift tests | `KshiftCoreTests` 424（25 skipped，0 failures）+ `KshiftFFITests` 5（0 failures）+ `KshiftAdapterBoundaryTests` 21（0 failures） | [mobile-topbar-identity-swift-test.txt](logs/mobile-topbar-identity-swift-test.txt) |
| 新增源码契约 | `WorkspaceSwiftUISourceTests` 20/20；`ToolbarCompositionTests` 37/37；覆盖 28pt `contextIdentityIcon`、单行项目名、禁止 subtitle / VStack / Circle 回退、项目上下文禁止被胶囊包裹、右侧紧凑操作胶囊、inline search、utility 完成栏、Calendar / Schedule / Board 顶部工具栏与 44pt 热区 | [mobile-topbar-identity-targeted-tests.txt](logs/mobile-topbar-identity-targeted-tests.txt) |
| 视觉夹具 | `WorkspaceLauncherVisualTests/testAdaptiveDesktopToMobileViewportRendersAcrossBreakpointsAndThemes` 1/1；19 张 PNG（桌面对照、边界、Board/WorkList/Calendar/PeopleSchedule × Light/Dark/Accessibility 3、Settings、Management、Mobile Task Editor 简约/详情）；顶部与页内工具栏胶囊在 402pt Light/Dark/Accessibility 3 均无裁切、无横向溢出 | [mobile-topbar-identity-visual-fixture.txt](logs/mobile-topbar-identity-visual-fixture.txt)、[screenshots](screenshots/) |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ...` exit 0 | [mobile-topbar-identity-builds.txt](logs/mobile-topbar-identity-builds.txt) |
| iOS Simulator Debug build | `xcodebuild ... -scheme Kshift-iOS ... -destination 'platform=iOS Simulator,name=iPhone 18 Pro'` exit 0 | [mobile-topbar-identity-builds.txt](logs/mobile-topbar-identity-builds.txt) |
| R0 / R4-R5 | `./scripts/check-r0.sh` 与 `./scripts/check-r4-r5.sh` 通过，exit 0 | [mobile-topbar-identity-r0.txt](logs/mobile-topbar-identity-r0.txt)、[mobile-topbar-identity-r4-r5.txt](logs/mobile-topbar-identity-r4-r5.txt) |
| 真实窗口 trace | 402 初始 mobile → 1180 desktop；790 保持 desktop（滞回）；768 进入 mobile 并 snap 402×735；800 回 desktop 恢复 1180×719；再 768 回 mobile 402×735；路由在 desktop/mobile 间保留 | [window-trace.txt](logs/window-trace.txt)、[window-sizes.txt](logs/window-sizes.txt) |
| 外部 AX audit（主壳层） | 2026-12-29 顶部图标化后重跑 Launcher / Todos / Board / Calendar / Schedule / Search：全部 **0 issue / 0 duplicate / 0 missing**，项目图标 `accessibilityHidden` 且上下文按钮完整 AX label 仍可访问；旧有 Context / Calendar 五模式 / sheet 审计保持通过 | [ax/](ax/)、[mobile-topbar-identity-builds.txt](logs/mobile-topbar-identity-builds.txt) |
| 外部 AX audit（sheet 流程） | Context / Filter / Settings / Workspace Management / Task Detail / Task Editor（标题工具栏 / 描述 Markdown 工具栏）：全部 **0 issue / 0 duplicate / 0 missing** | [ax/](ax/) |
| 视觉与状态检测 | mobile 各视图无桌面 `ProjectTabBar` / sidebar / SummaryStrip；顶部左侧为无底板单行身份（28pt 彩色圆角图标 + 名称 + chevron，无 subtitle），标准行 44pt 与右侧操作胶囊齐平；右侧搜索与 Overflow 为一个紧凑 Liquid Glass 操作胶囊；inline search、utility 完成栏与 Calendar/Schedule/Board 顶部工具栏保持悬浮胶囊；无全宽 `.bar` 或顶部分隔线；Board 单列、Todo 分组、Schedule 单日期导航 + 7 日条、Calendar 固定 gutter；TaskEditor/Detail 为移动 sheet；主创建入口只有 FAB | [MobileGlassChrome.swift](../../../Sources/KshiftUI/Mobile/MobileGlassChrome.swift)、[MobileShellView.swift](../../../Sources/KshiftUI/Mobile/MobileShellView.swift) |
| 关系审计 | Task #645 与 Feature #644 / Acceptance #646 的原生父子与 blocked_by 审计通过（0 error / 0 warning） | [mobile-topbar-identity-issue-relations.txt](logs/mobile-topbar-identity-issue-relations.txt) |

## 验证命令

```bash
env -u KSHIFT_ENDPOINT -u KSHIFT_TOKEN -u KSHIFT_CA_PATH \
  -u KSHIFT_ACTOR_ID -u KSHIFT_DEMO_MODE -u KSHIFT_INITIAL_VIEW_MODE \
  swift test

KSHIFT_LAUNCHER_VISUAL_DIR="/tmp/k645-topbar-iteration-v2/visual-final" \
swift test --filter WorkspaceLauncherVisualTests/testAdaptiveDesktopToMobileViewportRendersAcrossBreakpointsAndThemes

./scripts/check-r0.sh
```

真实 App 以 `KSHIFT_DEMO_MODE=1 KSHIFT_USE_FFI=0 KSHIFT_ADAPTIVE_WINDOW_TRACE=1` 启动 Debug App，外部 AX size setter 按 `1180 → 790 → 768 → 800 → 768` 走查；窗口尺寸与模式事件见 [window-trace.txt](logs/window-trace.txt) 与 [window-sizes.txt](logs/window-sizes.txt)。各页面与 sheet 的 AX 结果由 `scripts/audit-macos-accessibility.swift` 采集，结果全部为 0 issue / 0 duplicate / 0 missing。移动编辑器另外在真实 App 中验证了标题工具栏菜单选择更新 P2→P0、描述工具栏 B 命令实际应用 Markdown、`…` 二级菜单展示删除线/行内代码/有序待办/引用/链接/实时预览/源码，以及移动日历/Schedule 编辑入口转为 sheet。

## 验收边界与未覆盖

**已由桌面缩窗 + 源码/视觉夹具覆盖**：`≤768 / ≥800` 断点与 `769...799` 滞回、402pt 标准移动视口锁定、独立 iOS 壳层、四 Tab 路由、inline 搜索、Overflow、上下文/设置/管理/新建工作区/筛选/任务编辑/详情 sheet、单列 Board、分组 Todo、日期条 Schedule、固定 gutter Calendar、Light / Dark / Accessibility 3、44pt 关键热区、跨模式路由与状态保留、外部 AX audit。

**未运行 / 必须真机验证**（不得以桌面缩窗或 iOS Simulator build 替代）：

- iOS 真机安全区（刘海 / Home 条）与圆角避让。
- 真机软键盘弹出、输入遮挡与键盘避让。
- 真实触控手势、边缘返回与系统分享/权限弹窗。
- 真机 DPR / GPU 合成路径与性能。
- iOS 后台 / 弱网 / App Lifecycle。
- 本次只完成 iOS Simulator Debug build，未在真机运行；桌面缩窗只验证布局与状态保留。

本次未发布、未替换 `/Users/wyz/Applications/Kshift.app`；真实本地验收使用当前 worktree 的 Debug App。

## Worktree

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-645-adaptive-mobile-viewport`
- Branch：`issue/645-adaptive-mobile-viewport`
- Base：`origin/main` `fcf958ee7818eeb8533763a9ff54c737a17b24af`
