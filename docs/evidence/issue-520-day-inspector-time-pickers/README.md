---
slug: /evidence/issue-520-day-inspector-time-pickers
title: Issue #520 — 日模式紧凑检查器、只读表单预览与日期时间下拉控件
type: evidence
status: review
updated: "2026-12-21"
owner: "@wyz541"
keywords:
  - Calendar
  - Day Inspector
  - Task Editor
  - Popover
  - HIG
description: 记录日模式紧凑迷你月历、只读表单预览与 Markdown 编辑 Popover，以及任务编辑器图形日历 Popover、时间下拉菜单的真实 App、AX、视觉夹具和构建验证证据。
---

# Issue #520 — 日模式紧凑检查器、只读表单预览与日期时间下拉控件

## 结论

PASS（本地实现、真实 App 走查、AX audit、全量 Swift tests、macOS / iOS Debug build 与静态门禁已通过；等待 PR 合并及 `@wyz541` UX 终态验收）。

日模式右侧检查器现在使用按需 5/6 周迷你月历、只读表单预览和固定底部操作栏；描述使用渲染后的 Markdown 预览，点击后打开 anchored Task Editor Popover。任务编辑器的开始/结束日期改为无边框日期按钮并打开原生 graphical `DatePicker` 日历 Popover；时间改为原生 `Menu`，开始时间为 30 分钟步进列表，结束时间为相对时长列表并显示目标时间与时长。

## 根因与修正

- **日模式检查器信息结构不可读**：旧实现固定渲染 6 周迷你月历，把状态/优先级/负责人压成多个胶囊，并将原始 Markdown 文本直接显示在 `详情` 区域。新实现：
  - 优先级独占语义色底板，底板内显示 `flag.fill` 与 `P0`–`P3` 代码（P0 红、P1 橙、P2 蓝、P3 中性灰）；状态不再使用底板，保持状态语义图标 + 主文本标签，避免两个同形胶囊争夺视觉焦点。
  - `PlannerCalendarLayout.compactDisplayedDays` 按当月所需周数返回 5 或 6 周，月份刚好容纳时省略整行不属于当月的尾部日期；macOS 每格保持 32pt 指针目标，iOS / compact 使用 44pt。
  - `PlannerCalendarDayInspector` 按 Task Editor 同序显示标题、Markdown 描述、优先级、状态、负责人、全天、开始、结束和标签；标签列固定，值列左对齐，Accessibility 字号回退为上下堆叠。
  - 描述预览使用 `KshiftMarkdownText` 渲染；整个描述区域是按钮，点击后在预览位置打开 anchored Task Editor Popover，保存走既有 `task.update` typed command。
  - 「打开详情」与「编辑任务 / 编辑时间块」收敛到固定底部操作栏，滚动详情区不再裁掉操作入口。
- **任务卡片底板误用完成态颜色**：旧实现的时间块、全天任务、月历事项和人员排期日历芯片都用 `TaskStatus.tint` 填充底板与左侧色条，导致已完成且优先级为 P2 的 `Done item` 显示为绿色，而不是 P2 蓝色。新实现：
  - 所有日历任务卡片的底板、左侧色条和描边改用 `TaskPriority.tint`：P0 红、P1 橙、P2 蓝、P3 中性灰；P3 使用较低的中性透明度。
  - 状态语义保留在状态图标与文本上：`Done item` 的卡片为 P2 蓝色，状态图标仍为绿色完成符号；右侧预览同步显示蓝色 `P2` 底板与绿色「已完成」。
  - 覆盖日 / 三日 / 周时间块、全天卡片、月历事项芯片与人员排期日历芯片；`ToolbarCompositionTests.testCalendarTaskSurfacesUsePriorityColorWhileStatusRemainsSemanticIcon` 锁定该语义。
- **常态与聚焦态填充层级不够明显**：旧实现浅色模式常态/选中填充仅 `0.11 → 0.24`，深色模式仅 `0.19 → 0.32`，且选中时左侧色条宽度不变，聚焦后的卡片仍像浅色常态卡。新实现：
  - 新增 `PlannerCalendarTaskSurface` 统一计算优先级底板强调：非中性优先级浅色常态/悬停/选中为 `0.08 / 0.17 / 0.34`，深色为 `0.17 / 0.27 / 0.48`；P3 中性优先级为浅色 `0.05 / 0.10 / 0.20`、深色 `0.11 / 0.17 / 0.30`；Reduce Transparency 下为 `0.16 / 0.24 / 0.40`（P3 `0.11 / 0.17 / 0.26`）。
  - 选中或键盘聚焦时时间块左侧优先级色条 `3pt → 5pt`，全天卡片 `2.5pt → 4pt`；时间文字提升至 `primary.opacity(0.82)`，不增加蓝色 focus ring 或外扩描边。
  - 全天卡片的选中态不再叠加 accent stroke，改为与时间块一致的填充 + 色条强调，并接入 `FocusState` / `focusEffectDisabled()`。
  - `CalendarTimeBlockTests` 新增 `testCalendarTaskSurfaceSeparatesRestingHoverAndSelectedPriorityFill`，在 Light / Dark / Reduce Transparency 与 P0–P3 组合下强制 `resting < hover < selected` 且 `selected ≥ 2 × resting`。
- **任务编辑器日期/时间控件不符合 Apple Calendar 交互**：旧实现使用两个 inline compact `DatePicker`，没有独立的时间列表，也难以在点击日期时呈现系统图形日历。新实现：
  - `TaskEventDateButton` 显示项目时区 `YYYY/MM/DD` 的无边框日期文本，点击打开原生 graphical `DatePicker` 日历 Popover；选中日期后回填并关闭，跨日/跨午夜语义沿用 `TaskEventSchedulePolicy`。
  - 开始时间使用原生 `Menu`，列出 00:00–23:30 的 30 分钟步进，同时保留已有非 30 分钟值（如 10:15）。
  - 结束时间使用原生 `Menu`，按开始时间列出 30 分钟步进的相对时长，每项显示目标时间与时长，并用原生 `Toggle` 勾选当前值；已有 15 分钟粒度值不会丢失。
  - 全天模式隐藏时间菜单，仅保留日期按钮；取消勾选后恢复记忆时间块或项目当前时间的 60 分钟预设。
  - 所有新控件补齐 `32pt` macOS / `44pt` compact/iOS AX 热区；`Color.clear` 形状仅作为 AX 布局承载，不改变视觉。
- **AX audit 对 AppKit 图形日历误报**：`NSDatePicker` graphical 样式会暴露 3 个约 `7×7` 的月份导航按钮，均为无应用 identifier 的 AppKit 内部控件，无法由 Kshift 调整尺寸。`scripts/audit-macos-accessibility.swift` 仅对 `AXDateTimeArea` 内、空 identifier 的系统子控件增加 `native-date-picker` 豁免；应用自有控件仍按 20×20 下限和唯一 identifier 审计。

## Before / After

Before 来自 `main`（`8442d4ee`）Debug App 的真实日视图；After 来自本工作树 Debug App，使用相同 demo 项目与 2026-12-21 数据。

| 场景 | Before | After |
| --- | --- | --- |
| 日模式右侧检查器 | ![Before day inspector](before/day-inspector.png) | ![After day inspector](after/day-workspace-light.png) |
| Done item · 已完成 + P2 | ![Before green P2 card](before/done-item-green-p2.png) | ![After P2 blue card](after/done-item-p2-card-light.png) |
| 常态 / 选中聚焦态对比（Dark） | 旧常态/选中填充差仅 `0.19 → 0.32`，色条不变 | ![Normal card](after/focus-contrast-normal.png) / ![Selected card](after/focus-contrast-selected.png) |
| 任务编辑器 · 日期图形日历 Popover | 旧 compact DatePicker | ![Date picker popover](after/date-calendar-popover-light.png) |
| 任务编辑器 · 结束时间下拉菜单 | 无时间菜单 | ![End time menu](after/end-time-menu-light.png) |
| 点击 Markdown 描述 · anchored Task Editor Popover | 原始 Markdown 文本 | ![Markdown anchored popover](after/markdown-editor-popover-light.png) |
| 视觉夹具 · Light | 旧 6 周、大间距文本块 | ![Light inspector](after/fixture/day-inspector-light.png) |
| 视觉夹具 · Dark | — | ![Dark inspector](after/fixture/day-inspector-dark.png) |
| 视觉夹具 · Accessibility 3 | — | ![AX3 inspector](after/fixture/day-inspector-accessibility3.png) |
| Task Editor 视觉夹具 · Light / Dark / AX3 | — | [Light](after/fixture/task-editor-light.png) / [Dark](after/fixture/task-editor-dark.png) / [AX3](after/fixture/task-editor-accessibility3.png) |

Before 可见：迷你月历固定 6 周（Nov 29 – Jan 9，末尾多出一整行 Jan 3–9）；详情区直接暴露 `## 发布准备` 等原始 Markdown 符号，没有结构化表单预览。After 可见：2026-12 使用 5 周（Nov 29 – Jan 2），标题、渲染后的 Markdown、优先级、状态、负责人、全天、开始、结束、标签按 Task Editor 顺序呈现，底部操作固定可见。

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| 日视图 · 单击 `Ship brief` 时间块 | 右侧检查器显示渲染后的 `发布准备` Markdown 与表单预览；底部固定显示「打开详情」「编辑时间块」。 |
| 日视图 · 12 月迷你月历 | 使用系统首日（周日）计算 5 周：Nov 29 – Jan 2；选中日、今天和事项圆点正确；无第 6 行空周。 |
| 日视图 · 优先级 / 状态 | 优先级行使用独占语义色底板显示 `🏴 P1`；状态行无底板，仅显示状态语义图标 + `待处理` / `进行中` 等主文本，两行层级明确。 |
| 日视图 · `Done item`（P2 + 已完成） | 时间块底板、左侧色条与描边为 P2 蓝色，状态图标仍为绿色完成符号；右侧预览显示蓝色 `P2` 底板与绿色「已完成」，不再由完成态绿色覆盖优先级。 |
| 日视图 · 常态 / 选中聚焦态 | 未选中 `Done item` 为低透明度 P2 蓝底 + 3pt 左侧色条；选中后填充明显加深、左侧色条增至 5pt、时间文字对比度提升并出现 resize handles，聚焦差异清晰可辨且无蓝色 focus ring。 |
| 点击检查器 Markdown 描述 | 打开 anchored Task Editor Popover，Markdown 区域为实时预览编辑器。编辑并保存后，检查器预览立即更新，新增 `- [ ] 验收证据` 渲染为未勾选待办。 |
| 点击开始日期 `2026/12/21` | 打开原生 graphical `DatePicker` 日历 Popover；焦点进入 `AXDateTimeArea`。键盘 `Right` + `space` 选择 12/22 后自动回填、关闭日历，并同步移动结束日期。 |
| 点击开始时间 `09:00` | 打开原生 `Menu`；AX 暴露完整 00:00–23:30 的 30 分钟步进列表；选择 `10:00` 后开始时间更新为 10:00，结束时间按原 90 分钟时长变为 11:30。 |
| 点击结束时间 `10:30` | 打开相对时长 `Menu`；菜单项显示目标时间 + 时长（如 `10:30 · 1 小时 30 分钟`），当前项有原生勾选；跨午夜项显示 `次日 HH:mm`。选择 `12:00 · 2 小时` 后结束时间更新为 12:00。 |
| 勾选 / 取消全天 | 勾选后仅保留日期按钮，时间菜单隐藏；取消勾选后恢复 `09:00` / `10:30` 的记忆时间块。 |
| 保存时间块编辑 | 检查器预览更新为 `2026/12/22 10:00` / `2026/12/22 12:00`；任务从 12/21 日时间轴移除并进入 12/22，迷你月历圆点同步更新。 |

## AX 审计

全部由真实 Debug App 进程的外部 AX tree 使用 `scripts/audit-macos-accessibility.swift` 捕获：

| 审计 | 元素数 | 交互元素 | 结果 | 豁免 |
| --- | ---: | ---: | --- | --- |
| 日视图 + 检查器 | 371 | 79 | PASS — 0 issues / 0 duplicate identifiers | window 3、stepper 4、scroll 4 |
| 日视图 + Task Editor Popover | 442 | 119 | PASS — 0 issues / 0 duplicate identifiers | window 3、stepper 8、scroll 8 |
| Task Editor + 日期日历 Popover | 448 | 122 | PASS — 0 issues / 0 duplicate identifiers | 另含 `native-date-picker: 3`（AppKit 月份导航） |
| Task Editor + 开始时间 Menu | 507 | 119 | PASS — 0 issues / 0 duplicate identifiers | window 3、stepper 8、scroll 8 |
| 日视图 + 检查器（`Done item` P2） | 365 | 75 | PASS — 0 issues / 0 duplicate identifiers | window 3、stepper 2、scroll 2 |

审计文件：[day-inspector.json](ax/day-inspector.json)、[day-inspector-done-p2.json](ax/day-inspector-done-p2.json)、[day-inspector-editor.json](ax/day-inspector-editor.json)、[day-inspector-date-popover.json](ax/day-inspector-date-popover.json)、[day-inspector-time-menu.json](ax/day-inspector-time-menu.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN make swift-test` | PASS — FFI 5；Core 294（14 skipped）；Adapter 6；Swift Testing 7 |
| `KSHIFT_DAY_INSPECTOR_VISUAL_DIR=docs/evidence/.../after/fixture swift test --filter DayInspectorVisualTests` | PASS — 1 test，生成 6 张 Light / Dark / AX3 夹具 |
| `make mac-build` | PASS — `BUILD SUCCEEDED` |
| `make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 705 unique rule IDs |
| `python3 scripts/check_docs.py` | PASS — 269 Markdown / 18 JSON / 266 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 520` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

## 环境说明与未运行项

- 真实 App Before/After 使用 bundled `DemoKshiftClient`（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`）与固定日期 2026-12-21；不依赖 PostgreSQL 或远端服务。真实 PostgreSQL/FFI 联调测试在本次未单独运行；全量 `make swift-test` 中的 live FFI 用例因测试环境未配置 `KSHIFT_ENDPOINT` 而按预期跳过。
- macOS Debug App 已实际运行并完成键盘、鼠标、AX、Light 与 fixture Dark / Accessibility 3 检查；iOS Simulator Debug build 通过，iOS 真机触控、VoiceOver 与物理设备 DPI 未人工运行。
- 视觉夹具由 `Tests/KshiftCoreTests/DayInspectorVisualTests.swift` 渲染真实 SwiftUI `PlannerCalendarDayInspector` 与 `TaskEditorView`；仅在设置 `KSHIFT_DAY_INSPECTOR_VISUAL_DIR` 时运行，避免日常测试产生图片。
- Worktree 与 branch 保留，等待 PR 合并、证据迁移、清理批准与 `@wyz541` UX 终态验收。
