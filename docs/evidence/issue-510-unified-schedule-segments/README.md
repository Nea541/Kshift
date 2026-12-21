---
slug: /evidence/issue-510-unified-schedule-segments
title: Issue #510 — 统一日期段落与小时段落
type: evidence
status: review
updated: "2026-12-21"
owner: "@wyz541"
keywords:
  - Schedule Segments
  - Date Segment
  - Hour Segment
  - Calendar
  - Task Editor
  - Apple HIG
description: 记录任务编辑器排期字段重构为统一日期段落与小时段落的代码、Before/After 截图、真实 App 走查、AX 与测试证据。
---

# Issue #510 — 统一日期段落与小时段落

## 结论

PASS（实现、真实 App、AX、Swift tests、macOS/iOS Debug build 与 R0 已通过，等待 PR 合并及 UX 终态验收）。

任务编辑器不再同时展示互相竞争的「开始日期 / 截止日期 / 工时（小时或天）」和「全天 / 时间块」两套时间事实，而是统一为：

- **日期段落**：`starts_on → due_on` 的原生 compact 日期选择器 + 只读「共 N 天」。
- **小时段落**：原生 `不指定 / 时间块` 分段控制；启用后显示时间块日期、开始时间、15 分钟步进时长与计算出的起止时间（跨午夜显示「次日 HH:mm」）。

共享日历日 / 三日 / 周统一通过同一编辑器创建和编辑两类段落：空白小时格预填小时段落，全天列空白区域预填日期段落。

## 变更摘要

- 新增 `Sources/KshiftUI/TaskScheduleSegments.swift`：`TaskScheduleSegmentPolicy` 统一处理日期段落天数、时间块日期收敛、15 分钟吸附、默认/记忆时间块与跨午夜范围文案。
- 重构 `Sources/KshiftUI/TaskEditorView.swift`：
  - 移除 `TaskDurationUnit`、可编辑工时输入、工时 Stepper 与 `小时 / 天` 单位组。
  - 新增 `dateSegmentRow`、`dateSegmentSummary`、`hourSegmentRow`、`timeBlockRangeSummary`。
  - `ViewThatFits(in: .horizontal)` 为 regular / compact / Accessibility 宽度提供同一语义的垂直回退。
  - 保留 `rememberedTimeBlock`、clear patch、权威 snapshot、save/reopen 与负责人/优先级/状态语义。
  - 修正日期段落天数的 inclusive 计数（使用 `KshiftDate.daysBetween` 的现有 inclusive 结果，不再额外 `+1`）。
- 更新 `Sources/KshiftUI/CalendarTimelineView.swift`：
  - 全天列空白区域新增「新建日期段落」入口，预填 `plannedDate` 且 `time_block = nil`。
  - 空白小时格继续预填 60 分钟时间块，打开同一 `TaskEditorView`。
  - 全天任务点击仍进入既有详情流程，不被背景创建入口抢占。
- 更新 `docs/specs/ui.md`：`UI-EDIT-001`、`UI-CAL-011/012`、`UI-PPL-020/025/048`、`QA-UI-019`，新增 `UI-CAL-017`、`QA-UI-030`。
- 更新 `capabilities/ui-map.v1.json` 中编辑器与日历时间块的 UI surface 说明。
- 增加 `TaskScheduleSegmentPolicy`、日期段落草稿与编辑器结构覆盖测试。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 任务编辑器排期区域 | ![Before](before/user-schedule-controls.png) | ![Day hour segment](after/day-hour-segment-light.png) |
| 日视图 · 全天列新建日期段落 | 同上 | ![Day date segment](after/day-date-segment-light.png) |
| 周视图 · 统一日期 / 小时段落 | 同上 | ![Week unified](after/week-unified-segments-light.png) |
| 已有任务详情（日期范围 + 时间块） | 同上 | ![Task detail](after/task-detail-segments-light.png) |
| 暗色模式 | 同上 | ![Dark](after/week-unified-segments-dark.png) |
| Accessibility 3 | 同上 | ![AX3](after/week-unified-segments-ax3.png) |

Before 使用用户提供的原始排期控件截图；After 来自真实 PostgreSQL + FFI Debug App，`KSHIFT_NOW=2026-12-19T02:00:00Z`（Asia/Shanghai 10:00），项目 `Calendar Time Blocks` Revision 12。After 截图为 `screencapture -l` 捕获的 Kshift 窗口组，仅包含 Kshift 主窗口与编辑器面板。

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| 日历 · 日视图 · 点击全天列空白区域 | 打开新建任务 Popover；日期段落为 `2026/12/19 → 2026/12/19`，显示「共 1 天」；小时段落为「不指定」。 |
| 日历 · 日视图 · 点击空白小时格 | 打开同一编辑器；小时段落自动为「时间块」，显示日期、开始时间、1 小时、`10:30–11:30`。 |
| 日历 · 周视图 · 点击 `Dec 15` 全天列 | 打开新建任务 Popover；日期段落预填 `2026/12/15`；小时段落为「不指定」。 |
| 日历 · 周视图 · 点击空白小时格 | 打开同一编辑器；小时段落预填日期与 15 分钟吸附的开始时间，时长 1 小时。 |
| 周视图 · 点击已有全天任务 `Review window` | 仍打开任务详情，不触发日期段落新建。 |
| 日视图 · 双击 `Ship brief` | 任务详情同时显示日期段落 `2026/12/19 → 2026/12/19，共 1 天` 和小时段落 `2026/12/19 09:00，1 小时 30 分钟，09:00–10:30`，字段无损。 |

## AX 与真实渲染审计

| 审计 | 元素数 | 结果 |
| --- | ---: | --- |
| 日历 · 日视图（regular） | 353 | PASS — 0 issues / 0 duplicate identifiers |
| 日历 · 周视图（regular） | 416 | PASS — 0 issues / 0 duplicate identifiers |
| 周视图 · 新建任务 Popover（含日期/小时段落） | 407 | PASS — 0 issues / 0 duplicate identifiers |
| 已有任务 Sheet（含日期/小时段落） | 415 | PASS — 0 issues / 0 duplicate identifiers |
| 周视图 · Accessibility 3 Popover | 407 | PASS — 0 issues / 0 duplicate identifiers |

Audit 文件：[calendar-day.json](ax/calendar-day.json)、[calendar-week.json](ax/calendar-week.json)、[task-editor-popover.json](ax/task-editor-popover.json)、[task-editor-sheet.json](ax/task-editor-sheet.json)、[calendar-week-ax3.json](ax/calendar-week-ax3.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT ... KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 288 passed / 13 skipped / 0 failed；Adapter 6；Swift Testing 7 |
| `swift test --filter 'ToolbarCompositionTests|CalendarTimeBlockTests|MarkdownEditorTests'` | PASS — 52 passed / 0 failed（Toolbar 22、Calendar 11、Markdown 19） |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 705 unique rule IDs / 705 rule texts |
| `python3 scripts/check_docs.py` | PASS — 263 Markdown / 18 JSON / 260 unique slugs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 510` | PASS — 0 errors / 0 warnings |
| 真实 App AX audit | PASS — 353 / 416 / 407 / 415 / 407 元素，全部 0 issues / 0 duplicate identifiers |

## 环境说明与未运行项

- 本机登录 shell 预设了 `KSHIFT_ENDPOINT=https://localhost:7443`。未清理该变量直接运行 `make swift-test` 时，`RustFFIIntegrationTests` 会访问该外部端点并触发 `InvalidTransition`；使用 `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN ...` 清理测试环境后，canonical `make swift-test` 全量通过（13 个 live/环境相关测试跳过）。该失败不是本次变更的断言失败。
- iOS Debug Simulator build 已通过；iOS 真机触控、VoiceOver 和物理设备 DPI 未人工运行。
- 真实 App 走查覆盖了新建日期段落、新建小时段、已有任务的日期范围 + 时间块展示和点击已有全天任务；时间块的 save / clear / cross-midnight typed command 由 `CalendarTimeBlockTests` 覆盖，本轮未重新做鼠标拖拽 resize。
- 保留 `@wyz541` 的清理批准流程；Worktree 与 branch 暂不清理，待 PR 合并和 UX 验收完成后再处理。
