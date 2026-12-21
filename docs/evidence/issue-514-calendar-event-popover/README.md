---
slug: /evidence/issue-514-calendar-event-popover
title: Issue #514 — 日历事件与空白时段使用点击位置锚定的任务 Popover
type: evidence
status: review
updated: "2026-12-21"
owner: "@wyz541"
keywords:
  - Apple Calendar
  - Popover
  - Anchored
  - Quick Edit
  - Calendar Time Block
description: 记录日历事件、空白时间格、全天列和日视图详情栏从 Sheet / 工具栏锚点修正为点击位置 anchored Popover 的真实 App、AX 与测试证据。
---

# Issue #514 — 日历事件与空白时段使用点击位置锚定的任务 Popover

## 结论

PASS（实现、真实 App、AX、全量 Swift tests、macOS / iOS Debug build 与静态门禁已通过；等待 PR 合并和 UX 终态验收）。

日历内的时间块、全天事件、空白时间格、全天列和日视图右侧编辑入口现在都使用带箭头的 SwiftUI 原生 Popover，并锚定到实际点击的事件或位置。显式「打开详情」菜单/按钮仍保留完整的任务详情 Sheet。

## 根因与修正

- 根因一：`PlannerCalendarTimeBlock` 与 `PlannerCalendarAllDayChip` 单击调用 `model.presentDetails(task)`，打开 `KshiftRootView` 的 `.sheet`，与 `UI-EDIT-001` 的 anchored quick-edit Popover 规则冲突。
- 根因二：空白小时格与全天列点击写入全局 `model.editorDraft`，由工具栏「+ 新建任务」的 Popover 消费，导致 Popover 锚点落在工具栏而不是点击位置。
- 根因三：日视图右侧「编辑任务 / 编辑时间块」调用 `model.presentEdit(task)`，但根视图只消费 `draft.isNew`，已有任务编辑被静默忽略。
- 修正：
  - `PlannerCalendarTimeBlock` 与 `PlannerCalendarAllDayChip` 各自持有局部 `TaskDraft?`，单击打开 `TaskEditorView(.anchoredPopover)`；`打开详情` 上下文菜单/辅助功能动作继续打开 Sheet。
  - `PlannerCalendarTimelineView` 为空白小时格与全天列分别保存局部 draft 与 `UnitPoint` 锚点，通过 `attachmentAnchor: .point(...)` 在点击区域呈现 Popover；日期、时间块与全天预设保持 #512 规则。
  - `PlannerCalendarDayInspector` 的编辑按钮绑定局部 draft，并在按钮上打开 anchored Popover；详情按钮不变。
  - 月历任务 chip 与列表行同样使用局部 occurrence key + anchored Popover；显式详情菜单和溢出菜单继续打开 Sheet。
  - `TaskEditorPopoverModifier` 新增 `PopoverAttachmentAnchor` 参数；`KshiftRootView`、`TaskCreationButton` 统一复用该 modifier，保留系统 `.presentationCompactAdaptation(.popover)`。
  - 删除无消费者的 `AppModel.presentEdit`，避免全局 `editorDraft` 静默丢失编辑请求。
- 更新 `docs/specs/ui.md`：`UI-EDIT-001`、`UI-CAL-011`、`UI-CAL-015`、`UI-PPL-026`、`QA-UI-030`。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 单击已有时间块 `Ship brief` | ![Event click opens Sheet](before/event-click-opens-sheet.png) | ![Time-block anchored Popover](after/timeblock-edit-popover.png) |
| 空白小时格 / 日历新建 Popover 的锚点 | ![Toolbar anchor shared by blank-slot creation](before/calendar-creation-toolbar-anchor.png) | ![Blank slot anchored new-event Popover](after/blank-slot-new-event-popover.png) |
| 全天列空白区域新建 | 同 Before（复用了工具栏锚点） | ![All-day column anchored Popover](after/all-day-column-new-event-popover.png) |
| 单击全天事件 `Tomorrow` | 同 Before（打开 Sheet） | ![All-day event edit Popover](after/all-day-event-edit-popover.png) |
| 日视图右侧「编辑时间块」 | 同 Before（无响应） | ![Day inspector edit Popover](after/day-inspector-edit-popover.png) |
| 暗色模式 | — | ![Dark anchored Popover](after/three-day-timeblock-edit-popover-dark.png) |
| Accessibility 3 | — | ![AX3 anchored Popover](after/three-day-timeblock-edit-popover-ax3.png) |

缺省三日视图基线见 [three-day-main.png](after/three-day-main.png)。After 截图使用真实 PostgreSQL + FFI Debug App、`KSHIFT_NOW=2026-12-19T02:00:00Z`（Asia/Shanghai 10:00）、项目 `Calendar Time Blocks` Revision 12，并由 `screencapture -l` 捕获 Kshift 窗口组；可看到 Popover 箭头明确指向事件或点击区域。

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| 三日视图 · 单击 `Ship brief` 时间块 | 打开 `编辑任务` anchored Popover，箭头指向 `Ship brief`；背景日历保持可见，不再出现居中 Sheet。 |
| 三日视图 · 点击周一空白小时格 | 打开 `新建任务` Popover，箭头指向点击列；`全天` 未勾选，开始/结束预填 `2026/12/21 10:30` → `11:30`。 |
| 三日视图 · 点击周一全天列空白区域 | 打开 `新建任务` Popover，箭头指向该列；`全天` 已勾选，仅显示 `2026/12/21` 开始/结束日期。 |
| 三日视图 · 单击 `Tomorrow` 全天事件 | 打开 `编辑任务` anchored Popover，箭头指向全天 chip；`全天` 已勾选，只显示日期。 |
| 日视图 · 选中 `Ship brief` 后点击右侧「编辑时间块」 | 在右侧按钮上打开 anchored Popover，箭头指向按钮；开始 `09:00`、结束 `10:30` 正确。 |
| 日视图 · 点击「打开详情」 | 仍打开完整任务详情 Sheet，显式详情语义未被 weak edit 覆盖。 |
| 列表视图 · 单击 `Ship brief` 行 | 打开 anchored `编辑任务` Popover，不再打开 Sheet。 |
| 月历视图 · 单击 `Review window` chip | 打开 anchored `编辑任务` Popover，任务日期范围与负责人保持正确。 |
| 暗色模式 / Accessibility 3 | Popover 保持原生材质、方向与箭头，AX3 下行布局可滚动、无截断或重复 identifier。 |

## AX 与真实渲染审计

| 审计 | 元素数 | 结果 |
| --- | ---: | --- |
| 三日时间块编辑 Popover | 405 | PASS — 0 issues / 0 duplicate identifiers |
| 三日空白小时格新建 Popover | 390 | PASS — 0 issues / 0 duplicate identifiers |
| 三日全天列新建 Popover | 382 | PASS — 0 issues / 0 duplicate identifiers |
| 日视图详情栏编辑 Popover | 455 | PASS — 0 issues / 0 duplicate identifiers |
| 暗色模式时间块 Popover | 391 | PASS — 0 issues / 0 duplicate identifiers |
| Accessibility 3 时间块 Popover | 397 | PASS — 0 issues / 0 duplicate identifiers |

Audit 文件：[three-day-timeblock-edit-popover.json](ax/three-day-timeblock-edit-popover.json)、[three-day-blank-slot-new-popover.json](ax/three-day-blank-slot-new-popover.json)、[three-day-all-day-column-new-popover.json](ax/three-day-all-day-column-new-popover.json)、[day-inspector-edit-popover.json](ax/day-inspector-edit-popover.json)、[three-day-timeblock-edit-popover-dark.json](ax/three-day-timeblock-edit-popover-dark.json)、[three-day-timeblock-edit-popover-ax3.json](ax/three-day-timeblock-edit-popover-ax3.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT ... KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 288 passed / 13 skipped / 0 failed；Adapter 6；Swift Testing 7 |
| `swift test --filter ToolbarCompositionTests` | PASS — 23 passed / 0 failed（含新增 anchored Popover 结构回归测试） |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 705 unique rule IDs / 705 rule texts |
| `python3 scripts/check_docs.py` | PASS — 266 Markdown / 18 JSON / 263 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 15 command variants / 55 client methods / 62 FFI symbols / 21 utilities |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 514` | PASS — 0 errors / 0 warnings |
| 真实 App AX audit | PASS — 405 / 390 / 382 / 455 / 391 / 397 元素，全部 0 issues / 0 duplicate identifiers |

## 环境说明与未运行项

- `make swift-test` 在清理继承的 `KSHIFT_*` 测试变量后运行，避免 live FFI 测试访问外部端口。
- 真实 App 使用现有验收 scratch `/Users/wyz/workspace/scratch/kshift-timeblock-acceptance-20261219-191903-46581` 与本地 `kshift-server`（`https://localhost:57810`），没有写入新的测试数据。
- iOS 真机触控、VoiceOver 与物理设备 DPI 未人工运行；iOS Simulator Debug build 通过，Popover 的共享 SwiftUI 路径由 macOS 走查与结构测试覆盖。
- 月历 chip 与列表行的 anchored Popover 已由真实 App 点击走查、结构测试、共享组件编译与全量测试覆盖；本轮截图走查聚焦三日 / 日视图的主要点击路径。
- Worktree 与 branch 暂保留，等待 PR 合并及 `@wyz541` UX 终态验收后再按 #514 清理批准流程处理。
