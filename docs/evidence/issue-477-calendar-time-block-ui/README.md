---
slug: /evidence/issue-477-calendar-time-block-ui
title: Issue #477 — 日历时间块交互落地
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Calendar
  - Time Block
  - SwiftUI
  - macOS
  - iOS
  - Apple HIG
  - Accessibility
description: 记录共享 SwiftUI 日历时间轴的落地证据：日 / 三日 / 周 / 月 / 列表五视图、重叠 lane、跨午夜续段、任务编辑器时间块字段、真实 Server 写入往返、Before/After 与 AX 审计。
---

# Issue #477 — 日历时间块交互落地

## 结论

PASS（本地 Swift tests、macOS / iOS Debug build、真实 PostgreSQL Server + FFI App、真实 App 五视图 AX audit 与仓库门禁均通过，等待 PR 合并）。时间块消费 Core / Server 权威 `task.update` / `task.create` 合同，不保存本地伪状态。

## 实现范围

- Core / Client 投影：`TaskItem` 消费 `planned_on`、`plannedOn`、`timeBlockDate`；`CreateTaskCommand` / `UpdateTaskCommand` 携带 `plannedDate`，FFI JSON 与 DemoClient 统一传播时间块和计划日期。
- 布局引擎：`PlannerCalendarTimeLayout` 负责 15 分钟吸附、按 `planned_on` 锚定、跨午夜拆分当日段与次日续段、重叠块 lane 分配、全天带、月历排序、列表分组与时长/范围标签。带时间块的任务只出现在锚定日及跨午夜续段，不泄漏到后续日期的全天带。
- 时间轴：`PlannerCalendarTimelineView` 显示 00:00–24:00 小时刻度、全天带、当前项目时间指示线、空白时段点击新建、时间块拖拽移动 / 上下边缘调整时长 / 跨日拖拽 / 全天任务拖入、右键菜单、键盘与 VoiceOver 自定义动作。时间块优先保留标题；窄块在 Accessibility 大字号下回退为开始时间，避免省略号截断。
- 月历 / 列表：月历按时间排序并保留 `+N` 原生 Menu；锚定日跨午夜块显示完整 `23:00–次日 01:30`，续段显示 `00:00–01:30（续）`；列表按锚定日单次分组并显示时间范围、时长、状态、优先级和负责人。
- 任务编辑器：新增独立分组行，提供原生 `全天 / 时间块` 分段选择、项目时区日期、紧凑开始时间与 15 分钟步进时长 Stepper（15–1440 分钟）。macOS regular 下时间行与优先级 / 状态 / 日期控件共用同一左轴并保持单行；关闭时间块保存时发送 clear patch。
- 权威写入：移动、缩放、清除、设为全天与编辑器保存均调用 typed `task.update`；冲突、权限和非法范围显式失败，不伪装成功。`capabilities/ui-map.v1.json` 新增 `swiftui.calendar.timeblock` 并更新任务创建 / 编辑映射。

## Before / After

Before：`#475` 已提供共享日历五视图，但日 / 三日 / 周仍是自然日列，不支持小时时间轴、时间块、重叠 lane、跨午夜续段或编辑器时间字段。

| Before（#475 基线） | After（#477） |
| --- | --- |
| ![Before day](before/calendar-day-before.png) | ![After day](after/calendar-day.png) |
| ![Before three day](before/calendar-three-day-before.png) | ![After three day](after/calendar-three-day.png) |
| ![Before week](before/calendar-week-before.png) | ![After week](after/calendar-week.png) |
| ![Before month](before/calendar-month-before.png) | ![After month](after/calendar-month.png) |
| ![Before list](before/calendar-list-before.png) | ![After list](after/calendar-list.png) |

After 截图为真实 `Kshift-macOS.app`，使用 `KSHIFT_DEMO_MODE=1`、固定 `KSHIFT_NOW=2026-12-19T02:00:00Z`（Asia/Shanghai 10:00）与 DemoClient 夹具；仅用于界面与交互结构验收。

| Light 周视图 | Dark 周视图 | Accessibility 3 周视图 |
| --- | --- | --- |
| ![Light week](after/calendar-week-light.png) | ![Dark week](after/calendar-week.png) | ![Accessibility 3 week](after/calendar-week-accessibility3.png) |

## 真实 Server 与真实写入路径

- 真实链路：PostgreSQL 18.6 + `kshift-server` + Rust FFI + Debug `Kshift-macOS.app`，项目 `Calendar Time Blocks`，修订 R10，7 个任务（包含重叠时间块、跨午夜块、已完成时间块、全天任务、跨日任务与未分配任务）。
- 真实周视图：[live-week.png](live/live-week.png)（`model_loaded=true`，screenshot error 为 `null`）。
- 真实任务编辑器：[task-editor-time-block.png](live/task-editor-time-block.png)。时间块模式、日期、开始时间、时长 Stepper 与既有日期 / 工时行在同一中轴上；固定行宽后时长文本与微调箭头相邻，不再被推到行尾。
- 真实 UI → Server 写入往返：[live-write-roundtrip.txt](commands/live-write-roundtrip.txt)。通过真实任务编辑器把 `Ship brief` 时长从 90 分钟调到 105 分钟后保存，快照变为 Revision 11，`task.get` 返回 `duration_minutes: 105` / `version: 4`；再通过 UI 调回 90 分钟保存，快照变为 Revision 12，`task.get` 返回 `duration_minutes: 90` / `version: 5`。夹具已恢复原值。

## 真实 App AX 审计

使用 `scripts/audit-macos-accessibility.swift` 对真实 Server / FFI Debug App 执行外部 AX tree 审计：

| 视图 | 元素数 | 结果 |
| --- | ---: | --- |
| 日 | 303 | PASS — 0 issues / 0 duplicate identifiers |
| 三日 | 309 | PASS — 0 issues / 0 duplicate identifiers |
| 周 | 318 | PASS — 0 issues / 0 duplicate identifiers |
| 月 | 355 | PASS — 0 issues / 0 duplicate identifiers |
| 列表 | 277 | PASS — 0 issues / 0 duplicate identifiers |
| 周 / Accessibility 3 | 318 | PASS — 0 issues / 0 duplicate identifiers |

审计文件位于 [ax/](ax/)：
- [ax-day.json](ax/ax-day.json)
- [ax-three_day.json](ax/ax-three_day.json)
- [ax-week.json](ax/ax-week.json)
- [ax-month.json](ax/ax-month.json)
- [ax-list.json](ax/ax-list.json)
- [ax-week-accessibility3.json](ax/ax-week-accessibility3.json)

Accessibility 3 的主操作使用既有 `UI-BRD-004` 允许的 `add-task` 标识，regular 使用 `toolbar-add-task`；两种回退均保留了“新建任务”可访问标签、值和 help，未丢失操作。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `swift test` | PASS — KshiftCoreTests 284 passed / 13 skipped / 0 failed；FFI 5 passed；Adapter 6 passed；Swift Testing 7 passed |
| `CalendarTimeBlockTests` | PASS — 8 passed（跨午夜续段、重叠 lane、月历顺序、列表分组、15 分钟吸附、AppModel 权威写入、新任务 clear 语义、跨午夜 resize 不泄漏全天带） |
| `ToolbarCompositionTests` | PASS — 20 passed |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| 真实 Server App Before/After 截图 | PASS — 五视图、Light / Dark / Accessibility 3 与真实任务编辑器均已归档 |
| 真实 App AX audit（五视图 + AX3） | PASS — 六份 JSON 均 0 issues / 0 duplicate identifiers |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed`（含 UI boundary、platform boundary、catalog、reverse coverage） |
| `python3 scripts/check_spec_governance.py` | PASS — 8 active specs / 671 unique rule IDs / 671 unique rule texts |
| `python3 scripts/check_docs.py` | PASS — 259 Markdown / 18 JSON / 256 unique slugs |
| `./scripts/check-platform-boundaries.sh` | PASS — 81 UI mappings / 15 exceptions |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 15 command variants / 55 client methods / 62 FFI symbols / 21 utilities |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 477` | PASS — 0 errors / 0 warnings |
| Catalog SHA-256 | `0ea580b9d1f5076809e9c4c57e1f4afd64b02b0c61b070779a84839072e6b01d`（未改变） |

命令输出摘要见 [commands/verification-summary.txt](commands/verification-summary.txt)。

## 证据边界与未运行项

- iOS Debug build 已通过；iOS Simulator 手动逐视图点击、触控拖拽与物理设备 VoiceOver 朗读未人工运行。macOS / iOS 共用同一 shared SwiftUI 布局、AppModel 写入路径与 AX identifier 结构。
- 本轮在真实 App 中实际执行了编辑器时长 Stepper 保存往返与 CLI 回读；物理指针拖拽 / 边缘 resize / 右键菜单与空白时段点击未做人工鼠标走查，这些手势的 command 投影与状态变更由 `CalendarTimeBlockTests` / `ToolbarCompositionTests` 覆盖。
- 时间块 domain / Server / protobuf / PostgreSQL 合同来自已合并的 `#476`；本 Issue 未修改 capability catalog 或 Rust 合同，SHA-256 保持不变。
- Windows 不在此 Task 的 UI 实现范围；未修改 Windows 界面。
