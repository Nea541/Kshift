---
slug: /evidence/issue-475-calendar-presentations
title: Issue #475 — 共享日历多视图投影与视图切换
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Calendar
  - SwiftUI
  - macOS
  - iOS
  - Apple HIG
  - Natural Date
  - Accessibility
description: 记录共享 SwiftUI 日历入口的日 / 三日 / 周 / 月 / 列表五视图、自然日投影、范围导航、偏好持久化、真实 App Before/After 与 AX 证据。
---

# Issue #475 — 共享日历多视图投影与视图切换

## 结论

PASS（本地 Swift tests、macOS/iOS Debug build、真实 macOS App 截图、五视图 AX audit 与仓库静态门禁均通过，等待 PR 合并）。`日历` 侧栏入口现在提供同一套共享 SwiftUI `日 / 三日 / 周 / 月 / 列表` presentation、按项目时区和系统首日偏好计算的范围、自然日任务投影、范围导航与按 `workspaceID + tabID + projectID` 持久化；本轮不伪造时间块字段，小时级交互由 #477 继续承接。

## 实现范围

- 新增 `CalendarPresentation` 与 `PlannerCalendarProjection`：
  - `日`：选中自然日。
  - `三日`：从选中自然日起连续三天。
  - `周`：按系统首日偏好与项目时区计算七天。
  - `月`：复用六周网格与相邻月份弱化层级，显示受高度约束的事件 Chip 与 `+N` 溢出菜单。
  - `列表`：从选中自然日起连续十四天，按自然日分组，展示标题、日期范围、状态、优先级与负责人。
- `AppModel` 增加 `calendarPresentation`、`calendarDays`、`calendarRangeTitle`、`calendarVisibleTaskCount`、`setCalendarPresentation`、`shiftCalendarRange` 与 `selectCalendarToday`；范围导航按 1 / 3 / 7 / 1 月 / 14 天步进。
- `PlannerViewPreferences` 增加向后兼容的 `calendarPresentation`，缺失字段默认恢复为 `周`，并按 Workspace / Tab / Project 隔离。
- `PlannerView` 与 `KshiftRootView` 将日历 presentation、上一范围、今天、下一范围、搜索、筛选、排序与唯一 `+ 新建任务` 收敛到唯一工具栏；紧凑与 Accessibility 大字号使用 `ViewThatFits` 回退。
- 日 / 三日 / 周日期列、列表分组与月历日期格均支持点击任务打开详情、拖拽到其他自然日调用既有 `moveTask` 命令并交由服务端刷新权威快照；任务卡使用 `ViewThatFits` 优先隐藏优先级等次要信息，状态文案不再折行成竖排。
- 新增结构测试、范围/步长/首日偏好/跨日/列表投影/偏好恢复单元测试，以及 `capabilities/ui-map.v1.json` 的 `swiftui.calendar.presentations` 映射。

## Before / After

Before：`日历` 入口只有单一六周月历，工具栏无 presentation 选择，也没有日 / 三日 / 周 / 列表投影。

![Before month calendar](before/calendar-month-before.png)

After：同一入口切换为五视图；以下真实 `Kshift-macOS.app` 截图使用 `KSHIFT_DEMO_MODE=1`、固定 `KSHIFT_NOW=2026-12-19T10:00:00Z` 与 DemoClient 夹具，仅用于界面与交互结构验收。

| 视图 | After |
| --- | --- |
| 日 | ![After day](after/calendar-day.png) |
| 三日 | ![After three day](after/calendar-three-day.png) |
| 周 | ![After week](after/calendar-week.png) |
| 月 | ![After month](after/calendar-month.png) |
| 列表 | ![After list](after/calendar-list.png) |

| Light | Accessibility 3 |
| --- | --- |
| ![Light week](after/calendar-week-light.png) | ![Accessibility 3 week](after/calendar-week-accessibility3.png) |

## 真实 App 与 AX 审计

- `./scripts/audit-macos-accessibility.swift` 在真实 `Kshift-macOS.app` 上逐一审计五种 presentation：全部 `audit_passed=true`、`issue_count=0`、重复 AX identifier 为 0。
- 审计输出：
  - [ax-day.json](ax/ax-day.json)
  - [ax-three_day.json](ax/ax-three_day.json)
  - [ax-week.json](ax/ax-week.json)
  - [ax-month.json](ax/ax-month.json)
  - [ax-list.json](ax/ax-list.json)
- 审计过程中修复了两类实际命中问题：空日期列 `新建任务` 按钮触控目标不足，改为 `44×44`；月历 `+N` 溢出按钮目标不足且可能被格高裁切，改为 `28×24` 并为溢出行预留高度。
- 真实 App 中验证了周视图工具栏 `周` 选择器、Month 选择器、五视图切换、今天按钮、上一范围 / 下一范围与详情点击路径；月历 Dec 19 的 `+3` 溢出菜单可见且不再裁切。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `KSHIFT_FFI_PATH=... swift test` | PASS — `KshiftCoreTests` 275 passed / 13 skipped / 0 failed；FFI 5 passed；Adapter 6 passed；Swift Testing 7 passed |
| `PlannerBoardCalendarLayoutTests` | PASS — 8 passed（含五视图范围、步长、首周日、跨日列表分组、偏好兼容与项目会话恢复） |
| `ToolbarCompositionTests` | PASS — 含新增 `testCalendarEntryUsesSingleToolbarAndFivePresentations` |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| 真实 macOS App AX audit（五视图） | PASS — 五份 JSON 均 0 issues / 0 duplicate identifiers |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 653 unique rule IDs / 653 unique rule texts |
| `python3 scripts/check_docs.py` | PASS |
| `./scripts/check-platform-boundaries.sh` | PASS — 2 platforms / 80 mappings / 15 exceptions |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 15 command variants / 55 client methods / 62 FFI symbols / 21 utilities |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 475` | PASS — 0 errors / 0 warnings |

## 证据边界与未运行项

- iOS Debug build 通过；iOS Simulator 手动逐视图点击与物理设备 VoiceOver 人工朗读未运行。iOS 使用与 macOS 相同的 shared SwiftUI、相同 `CalendarPresentation` / `PlannerCalendarProjection` 与同一 AX identifier 结构。
- 本轮截图使用 `KSHIFT_DEMO_MODE=1` 夹具验证壳层、投影、密度、暗色 / 亮色与 Accessibility 3；生产 `RustClient` 的任务移动仍经由既有 typed command 并在服务端刷新，本轮不改 Rust 合同。
- Windows 不在本 Task 的 UI 实现范围；Windows 仍需编译与合同兼容，本 Task 未修改 Rust / FFI / catalog。
- 时间块小时轴、拖拽缩放、跨午夜块与任务编辑器时间字段不在本 Task 范围，由 #477 承接。
