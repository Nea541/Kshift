---
slug: /evidence/issue-525-task-editor-priority-layout
title: Issue #525 — 任务编辑表单比例、状态行与人员排期任务条优先级标签
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - Task Editor
  - People Schedule
  - Priority
  - Status
  - HIG
  - Visual Evidence
description: 记录任务编辑 Popover 收窄增高、优先级与状态独立分行，以及人员排期时间轴任务条移除 P0–P3 文本标签的真机视觉、AX、结构测试与构建证据。
---

# Issue #525 — 任务编辑表单比例、状态行与人员排期任务条优先级标签

## 结论

PASS（最终实现、真实 App 走查、AX 审计、视觉夹具、全量 Swift tests 以及 macOS / iOS Debug build 均已通过；等待 PR 合并与 `@wyz541` UX 终态验收）。

本次修复解决三个用户可见问题：

- 任务编辑器 Quick Edit Popover 从 `640pt × 620pt` 收窄增高为 `560pt × 700pt`，紧凑 anchored Popover 从 `320pt × 420pt` 调整为 `320pt × 480pt`，在不压缩系统控件的前提下让纵向字段层级更清晰。
- 优先级与状态不再挤在并排的 `priorityStatusRow` 中：两者分别使用独立的 grouped Form 行，状态固定位于优先级下方，并继续共享同一 label/control 轴线。
- 人员排期时间轴任务条不再渲染 `P0`–`P3` 文本胶囊；优先级继续由任务条底板语义色表达，VoiceOver 仍朗读优先级，标题与 `N 天` 跨度标签获得原来被 badge 占用的宽度。

## 根因与调整

1. `TaskEditorView` 在 regular macOS 下把优先级与状态合并到 `priorityStatusRow`，并为其引入独立的 `classicInlineField` 与短标签宽度；这打破了其他 Form 行的 label/control 对齐，也迫使 Popover 用更宽、更矮的固定尺寸容纳内容。
2. 移除 `TaskEditorScheduleLayout`、`usesStackedFormRows`、`priorityStatusRow`、`classicInlineField` 与 short-label-width 常量后，Sheet 与 Quick Edit Popover 统一渲染 `priorityFormRow` 和 `statusFormRow` 两个独立行。
3. `PeopleScheduleTaskCapsule` 曾按任务条宽度显示 `PriorityBadge`，并让标题预留 `priorityBadgeReservation`。移除 `showsPriorityBadge`、`priorityBadgeThreshold`、`priorityBadgeReservation` 与 `trailingContentSpacing` 后，任务条只保留状态图标、标题、跨度标签与优先级底板 tint。
4. `docs/specs/ui.md` 同步更新 `UI-EDIT-001`、`QA-UI-019`、`UI-PPL-020`、`UI-PPL-025`、`UI-PPL-042`、`UI-PPL-048`，明确编辑器的独立优先级/状态行、更新后的 Popover 尺寸，以及人员排期任务条禁止显示优先级文本胶囊的契约。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 编辑任务 Popover | 640×620，优先级与状态并排；[Before 截图](before/editor-popover-priority-status-row.png) | 560×700，优先级独立一行、状态紧随其下；[Light](after/editor-popover-light.png) / [Dark](after/editor-popover-dark.png) / [Accessibility 3](after/editor-popover-accessibility3.png) |
| 人员排期任务条 | 标题后显示 `4 天 • P0`；[Before 截图](before/task-bar-priority-tag.png) | 仅显示 `Schedule launch window` 与 `4 天`，底板保持 P0 语义 tint；[Light](after/people-schedule-light.png) / [Dark](after/people-schedule-dark.png) / [Accessibility 3](after/people-schedule-accessibility3.png) |

Before 截图来自用户提交的复现材料；After 截图为最终 Debug App 与固定窗口夹具输出。

## 实现结果

- `Sources/KshiftUI/TaskEditorView.swift`
  - 删除 `priorityStatusRow`、`classicInlineField` 与 regular-only 并排布局分支。
  - `taskEditorForm` 始终渲染 `priorityFormRow` 后接 `statusFormRow`。
  - Quick Edit Popover 尺寸更新为 regular `560pt × 700pt`、compact anchored `320pt × 480pt`；Sheet 保持 `800pt × 720pt`。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 人员排期时间轴任务条移除优先级文本胶囊及所有 badge 预留尺寸。
  - 保留优先级底板色、状态图标、标题、`N 天` 跨度、拖拽、状态菜单、Quick Edit 与 AX 优先级朗读。
- 测试
  - `ToolbarCompositionTests` 验证独立优先级/状态行、新尺寸、禁止重新引入 `priorityStatusRow`，以及任务条无 `Text(task.priority.code)`。
  - `PeopleScheduleTests` 更新任务条 trailing reservation 为仅跨度标签 + 右边距：`42pt` / `10pt`。
  - `DayInspectorVisualTests` 更新编辑器视觉夹具尺寸。
  - 新增 `TaskEditorPriorityLayoutVisualTests`，固定捕获 7 张 Light / Dark / Accessibility 3 / 940pt 窄屏夹具。

## 真实 App 走查

使用 bundled `DemoKshiftClient` 的最终 macOS Debug App 走查：

| 操作 | 实际结果 |
| --- | --- |
| 打开任务编辑 Popover | 宽度明显收窄、纵向更长；标题、Markdown 描述、优先级、状态、负责人和排期字段以 grouped Form 清晰纵向排列。 |
| 检查优先级与状态 | 优先级独占一行（P0/P1/P2/P3）；状态独占下一行（待处理/进行中/受阻/已完成）；两行标签与控件分别对齐。 |
| 切换 Light / Dark / Accessibility 3 | 控件无裁切或重叠，内容区可滚动，固定 footer 的“取消 / 保存”保持可见。 |
| 查看人员排期任务条 | `Schedule launch window` 后不再显示 `P0` 胶囊；`4 天` 跨度仍可读，任务条远端显示紧凑。 |
| 悬停、点击与 Quick Edit | 任务条仍可打开编辑 Popover；优先级底板色保留，AX 仍包含优先级语义。 |

## AX 审计

由最终 Debug App 的外部 AX tree 捕获：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Editor Popover Light | 387 | 81 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Editor Popover Dark | 387 | 81 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Editor Popover Accessibility 3 | 391 | 85 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| People Schedule Light | 306 | 44 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

审计文件：`ax/editor-popover-light.json`、`ax/editor-popover-dark.json`、`ax/editor-popover-accessibility3.json`、`ax/people-schedule-light.json`。

## 视觉夹具

`TaskEditorPriorityLayoutVisualTests` 在固定窗口尺寸下渲染最终视图：

- [people-schedule-1142-light.png](after/fixture/people-schedule-1142-light.png)
- [people-schedule-940-light.png](after/fixture/people-schedule-940-light.png)
- [people-schedule-1142-dark.png](after/fixture/people-schedule-1142-dark.png)
- [people-schedule-1142-accessibility3.png](after/fixture/people-schedule-1142-accessibility3.png)
- [editor-popover-560x700-light.png](after/fixture/editor-popover-560x700-light.png)
- [editor-popover-560x700-dark.png](after/fixture/editor-popover-560x700-dark.png)
- [editor-popover-560x700-accessibility3.png](after/fixture/editor-popover-560x700-accessibility3.png)

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 300（16 skipped，0 failed）；Adapter 6；Swift Testing 7 |
| `swift test --filter 'ToolbarCompositionTests|PeopleScheduleTests'` | PASS — 57 tests / 0 failures |
| `TaskEditorPriorityLayoutVisualTests` | PASS — 1 test / 7 张夹具 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` / `make ios-build` | PASS — 两个 `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 707 rules |
| `python3 scripts/check_docs.py` | PASS — 文档契约检查通过（详见 `commands/verification-summary.txt`） |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 525` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

逐项命令与结果见 [commands/verification-summary.txt](commands/verification-summary.txt)。

## 未覆盖与边界

- 真实 PostgreSQL + FFI live 集成未在本轮单独运行；全量 `make swift-test` 中 live FFI 用例按环境跳过。
- iOS 真机触控、VoiceOver 与物理设备 DPI 未人工运行；iOS Simulator Debug build 通过。
- Windows gpui 未运行；本 Issue 只修改共享 SwiftUI 编辑器与人员排期视图。
- 本次范围限定为人员排期时间轴的任务条 (`PeopleScheduleTaskCapsule`)；未改动其他日历/看板/菜单中的优先级表达方式。
- 不新增或修改 API、schema、Rust、proto 或持久化字段；复用现有 `TaskDraft`、`TaskPriority`、`TaskStatus`、`PeopleScheduleTaskSlice` 与 `task.update`。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-525-task-editor-priority-layout`
- Branch：`issue/525-task-editor-priority-layout`
- Base：`main@0cb23a1f`
- Evidence：本目录（Before/After、fixture、AX JSON、命令摘要、SHA256SUMS）
- 清理状态：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 的 UX 终态验收和清理批准。
