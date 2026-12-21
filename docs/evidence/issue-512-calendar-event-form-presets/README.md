---
slug: /evidence/issue-512-calendar-event-form-presets
title: Issue #512 — 按视图预设新事件并改为 Apple Calendar Starts/Ends 表单
type: evidence
status: review
updated: "2026-12-21"
owner: "@wyz541"
keywords:
  - Apple Calendar
  - All-day
  - Starts
  - Ends
  - Task Editor
  - Calendar Preset
description: 记录新事件按日/周视图预设、全天复选框、开始/结束日期时间表单、真实 App、AX 与测试证据。
---

# Issue #512 — 按视图预设新事件并改为 Apple Calendar Starts/Ends 表单

## 结论

PASS（实现、真实 App、AX、全量 Swift tests、macOS/iOS Debug build 与静态门禁已通过，等待 PR 合并和 UX 终态验收）。

新事件表单已收敛为 Apple Calendar event inspector 的三行结构：`全天`、`开始`、`结束`。不再展示上一版 `日期段落 / 小时段落` 两行、`不指定 / 时间块` segmented 或独立时长 Stepper。

## 根因与修正

- 根因：上一版把任务排期拆成「日期段落 + 小时段落」，并且通用新建入口没有读取当前日历 presentation，导致周视图默认不是全天、日视图默认不进入时间段。
- 修正：
  - `CalendarPresentation.newEventDefaultsToAllDay`：`.day` / `.threeDay` 为 `false`，`.week` / `.month` / `.list` 为 `true`。
  - `AppModel.newCalendarEventDraft` / `presentNewCalendarEvent` / `presentNewTaskForCurrentView` / `newTaskDraftForCurrentView`：统一给工具栏、空态、紧凑悬浮新建按钮提供视图 preset。
  - 显式点击全天列/日期空白仍传 `forcedAllDay: true`；显式点击空白小时格仍传该小时的时间块。
  - `TaskEditorView` 改为 `全天` checkbox、`开始`、`结束` 三行；非全天时每一个 Start/End 行包含日期与 24 小时制时间，全天时只显示日期。
  - `TaskEventSchedulePolicy` 统一 15 分钟吸附、默认 60 分钟、事件起止映射、跨午夜 duration 计算和午夜边界归属。
  - 表单控件达到 macOS 32pt / compact 44pt 点击热区（初轮 AX 发现 checkbox 16×16，已修复）。
- 更新 `docs/specs/ui.md`：`UI-EDIT-001`、`UI-CAL-011/012/017`、`UI-PPL-020/025/048`、`QA-UI-019/030`。
- 更新 `capabilities/ui-map.v1.json` 的 `swiftui.task.update.editor` 与 `swiftui.calendar.timeblock` surface 描述。

## Before / After

| 场景 | Before / 参考 | After |
| --- | --- | --- |
| 上一版 #510 的日期/小时段落 | ![Issue 510 date/hour segments](before/issue-510-date-hour-segments.png) | 见下方 After |
| 用户提供的 Apple Calendar 参考 | ![Apple Calendar reference](before/apple-calendar-reference.png) | — |
| 周视图 · 工具栏新建默认全天 | 同 Before | ![Week all-day default](after/week-all-day-default.png) |
| 周视图 · 取消勾选全天后的时间段 | 同 Before | ![Week timed after uncheck](after/week-uncheck-all-day.png) |
| 日视图 · 工具栏新建默认时间段 | 同 Before | ![Day timed default](after/day-timed-default.png) |
| 日视图 · 点击全天列的显式全天入口 | 同 Before | ![Day all-day explicit](after/day-all-day-explicit.png) |
| 已有时间块任务 `Ship brief` | 同 Before | ![Existing timeblock detail](after/existing-timeblock-detail.png) |
| 暗色模式 | 同 Before | ![Dark](after/week-timed-dark.png) |
| Accessibility 3 | 同 Before | ![AX3](after/week-timed-ax3.png) |

After 截图来自真实 PostgreSQL + FFI Debug App，`KSHIFT_NOW=2026-12-19T02:00:00Z`（Asia/Shanghai 10:00），项目 `Calendar Time Blocks` Revision 12；通过 `screencapture -l` 捕获 Kshift 窗口组，不包含其它应用。

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| 周视图 · 工具栏 `新建任务` | `全天` checkbox 已勾选；`开始` / `结束` 只显示 `2026/12/19` 日期。 |
| 周视图 · 取消勾选 `全天` | 显示日期与 24 小时时间：`2026/12/19 10:00` → `2026/12/19 11:00`（当前项目时间 10:00 吸附，时长 60 分钟）。 |
| 日视图 · 工具栏 `新建任务` | `全天` 未勾选；默认显示 `2026/12/19 10:00` → `2026/12/19 11:00`。 |
| 日视图 · 点击全天列空白区域 | `全天` 已勾选；只显示开始/结束日期。 |
| 日视图 · 点击空白小时格 | `全天` 未勾选；按点击时间预填 `10:30–11:30`。 |
| 日视图 · 双击 `Ship brief` | `全天` 未勾选；显示 `2026/12/19 09:00` → `2026/12/19 10:30`，既有 `timeBlock` 数据无损。 |

## AX 与真实渲染审计

| 审计 | 元素数 | 结果 |
| --- | ---: | --- |
| 日历 · 日视图（regular） | 353 | PASS — 0 issues / 0 duplicate identifiers |
| 日视图 · 时间段 Popover | 428 | PASS — 0 issues / 0 duplicate identifiers |
| 日历 · 周视图（regular） | 324 | PASS — 0 issues / 0 duplicate identifiers |
| 周视图 · 全天弹出表单 | 392 | PASS — 0 issues / 0 duplicate identifiers |
| 周视图 · 时间段弹出表单 | 401 | PASS — 0 issues / 0 duplicate identifiers |
| 周视图 · 暗色时间段弹窗 | 400 | PASS — 0 issues / 0 duplicate identifiers |
| 周视图 · Accessibility 3 时间段弹窗 | 400 | PASS — 0 issues / 0 duplicate identifiers |

Audit 文件：[day-main.json](ax/day-main.json)、[day-toolbar-popover.json](ax/day-toolbar-popover.json)、[week-main.json](ax/week-main.json)、[week-toolbar-all-day-popover.json](ax/week-toolbar-all-day-popover.json)、[week-toolbar-timed-popover.json](ax/week-toolbar-timed-popover.json)、[week-timed-dark.json](ax/week-timed-dark.json)、[week-timed-ax3.json](ax/week-timed-ax3.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN -u KSHIFT_ACTOR_ID -u KSHIFT_TLS_DOMAIN -u KSHIFT_DEMO_MODE -u KSHIFT_USE_FFI -u KSHIFT_INITIAL_VIEW_MODE KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 287 passed / 13 skipped / 0 failed；Adapter 6；Swift Testing 7 |
| `swift test --filter 'ToolbarCompositionTests|CalendarTimeBlockTests|ProjectNaturalDateTests'` | PASS — 36 passed / 0 failed（Toolbar 22、Calendar 10、ProjectNaturalDate 4） |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 705 unique rule IDs / 705 rule texts |
| `python3 scripts/check_docs.py` | PASS — 265 Markdown / 18 JSON / 262 unique slugs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 512` | PASS — 0 errors / 0 warnings |
| 真实 App AX audit | PASS — 353 / 428 / 324 / 392 / 401 / 400 / 400 元素，全部 0 issues / 0 duplicate identifiers |

## 环境说明与未运行项

- 测试环境继承登录 shell 的 `KSHIFT_ENDPOINT` 时会让 live FFI 测试访问外部端口；证据中的 canonical `make swift-test` 均在清理 `KSHIFT_*` 测试变量后执行。
- iOS Debug Simulator build 已通过；iOS 真机触控、VoiceOver、物理设备 DPI 未人工运行。
- 真实 App 走查覆盖视图 preset、全天 checkbox、开始/结束时间显示、显式全天/小时格入口和既有时间块任务展示；时间字段的连续鼠标步进与 iOS 物理设备上的时间滚轮未逐值人工运行，相关吸附和跨午夜计算由 `TaskEventSchedulePolicy` 单测与 `CalendarTimeBlockTests` 覆盖。
- Worktree 与 branch 暂保留，等待 PR 合并及 `@wyz541` UX 终态验收后再清理，清理需单独批准并通过 `make close-issue ISSUE=512` 关闭 Issue。
