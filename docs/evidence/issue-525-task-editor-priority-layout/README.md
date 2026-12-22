---
slug: /evidence/issue-525-task-editor-priority-layout
title: Issue #525 — 任务编辑简约/详情模式、原生标签行与人员排期任务条
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - Task Editor
  - People Schedule
  - Native Tags
  - Compact Mode
  - Detail Mode
  - HIG
description: 记录任务编辑器简约/详情模式（两种模式均保留 Markdown formatting toolbar）、原生标签行、优先级与状态独立分行，以及人员排期时间轴任务条移除 P0–P3 文本胶囊的最终视觉、AX、结构测试与构建证据。
---

# Issue #525 — 任务编辑简约/详情模式、原生标签行与人员排期任务条

## 结论

PASS（最终实现、真实 App 走查、4 组 AX 审计、10 张视觉夹具、全量 Swift tests 以及 macOS / iOS Debug build 均已通过；等待 PR #526 合并与 `@wyz541` UX 终态验收）。

本轮同时完成用户追加反馈：

- 任务编辑器提供原生 `简约 / 详情` 模式切换：简约模式面向日常 todo 和简单记录，收窄到 regular `420pt × 680pt`（compact anchored `320pt × 520pt`），保留紧凑 Markdown formatting toolbar 与多行输入（可隐藏实时预览 header），并保留全部元数据行；详情模式加宽到 `680pt × 720pt`，显示完整 Markdown workspace、formatting toolbar 与大编辑视口；Sheet 对应为 `680pt × 720pt` / `900pt × 760pt`。模式切换不丢失草稿。
- 标签从常驻自定义胶囊 + 内联输入重做为原生 menu-row：leading 状态圆点、`#tag +N` 摘要、trailing `chevron.up.chevron.down`；点击打开原生 popover，包含新建标签输入、checkmark 多选列表、清除与完成按钮。AX 标签列出完整已选标签。
- 优先级与状态继续是独立行，状态固定位于优先级下方，共享同一 label/control 轴线。
- 人员排期时间轴任务条继续移除 `P0`–`P3` 文本胶囊；优先级由底板语义色表达，VoiceOver 仍朗读优先级，保留状态图标、标题与 `N 天` 跨度。

## 根因与调整

1. `TaskEditorLayoutMode` 原先只在 Sheet 中使用，且 `detail` 仅显示描述 Form，丢失标题与全部元数据；Popover 没有模式切换，固定 `560pt × 700pt` 仍然过宽且压缩纵向内容。
2. 本轮把模式切换提升为共享 titlebar/header 控件；Sheet 与 Popover 共用 `taskEditorForm`，`简约` 隐藏实时预览 header、保留紧凑 Markdown formatting toolbar 并使用紧凑 pane，`详情` 显示完整 Markdown 工作区，两种模式都保留标题、优先级、状态、负责人、排期与标签行。
3. 原 `TaskTagEditor` 以自定义 `Capsule` 和常驻输入框铺在 Form 中，窄宽度下与固定 footer 争抢空间。新增 `TaskTagPicker` / `TaskTagPickerPopover`，主行改为类似 `WorkspaceSwitcherButton` 的原生 menu-row；多选列表使用 checkmark 与独立 AX identifier，容器不再覆盖子控件 identifier。
4. `TaskEditorView` 删除 `priorityStatusRow`、`classicInlineField` 与短标签列宽；`taskEditorForm` 始终渲染 `priorityFormRow` 后接 `statusFormRow`；标签从 `Section("标签")` 移入同一表单 Section 的 `tagFormRow`。
5. `PeopleScheduleTaskCapsule` 移除 `showsPriorityBadge`、`priorityBadgeThreshold`、`priorityBadgeReservation` 与优先级文本胶囊；`ScheduleTaskMetrics.trailingReservation(showSpanLabel:)` 只计算跨度标签与右边距。
6. `docs/specs/ui.md` 同步更新 `UI-EDIT-001`、`QA-UI-019`、`UI-PPL-020`、`UI-PPL-025`、`UI-PPL-042`、`UI-PPL-048`，最终契约见 [KS-UI](../../specs/ui.md)。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 编辑任务 Popover · 简约 | 640×620，优先级与状态并排，无模式切换；[Before](before/editor-popover-priority-status-row.png) | regular 420×680，简约模式保留紧凑 Markdown formatting toolbar（隐藏实时预览 header），优先级/状态独立行，原生标签行；[真实 App Light](after/editor-popover-light.png) |
| 编辑任务 Popover · 详情 | 没有独立详情模式；[Before](before/editor-popover-priority-status-row.png) | regular 680×720，完整 Markdown header + formatting toolbar + 大编辑视口，下方保留全部元数据；[真实 App Light](after/editor-detail-light.png) |
| 标签选择 | 常驻彩色胶囊 + 内联输入，窄宽度下占用 footer 空间 | 原生 menu-row 打开 checkmark 多选 popover + 新建标签输入与清除/完成；[真实 App Light](after/editor-tag-picker-light.png) |
| 人员排期任务条 | 标题后显示 `4 天 • P0` 文本胶囊；[Before](before/task-bar-priority-tag.png) | 仅显示标题与 `4 天`，底板保持 P0 语义 tint；[真实 App Light](after/people-schedule-light.png) / [Dark](after/people-schedule-dark.png) / [Accessibility 3](after/people-schedule-accessibility3.png) |

Before 截图为用户提交的复现材料；After 为最终 Debug App 与固定窗口视觉夹具输出。真实 App 简约 Popover 截图与 AX 已在最终构建上重跑，确认 Markdown formatting toolbar 可见；任务条 Dark / Accessibility 3 使用既有真实 App 捕获，本轮任务条代码未再改动；编辑器 Dark / Accessibility 3 使用最终视觉夹具覆盖。

## 实现结果

- `Sources/KshiftUI/TaskEditorView.swift`
  - `TaskEditorLayoutMode` 为 `.compact`（简约）/ `.detail`（详情），在 Sheet titlebar 与 Popover header 渲染原生 segmented `Picker`（AX identifier `task-editor-layout-mode`）。
  - 简约：Popover `420×680`、Sheet `680×720`，`showsHeader: false` / `showsToolbar: true`，紧凑描述 pane `64pt`（Popover）/ `96pt`（Sheet）。
  - 详情：Popover `680×720`、Sheet `900×760`，完整 Markdown workspace + formatting toolbar + `280pt`（Popover）/ `448pt`（Sheet）大视口；元数据行继续在下方可滚动访问。
  - 优先级/状态独立行；标签使用 `LabeledContent("标签") { TaskTagPicker(...) }`，不再有 `Section("标签")` 或 `TaskTagEditor` 常驻胶囊行。
- `Sources/KshiftUI/TaskTagsView.swift`
  - `TaskTagPicker` 使用圆点、摘要、`chevron.up.chevron.down` 和原生 popover；`TaskTagPickerPopover` 提供新建输入、checkmark 列表、清除与完成。
  - `TaskTagValues.toggling(_:in:)` 支持大小写不敏感多选；容器不附加会覆盖子控件 ID 的 accessibility identifier。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 移除时间轴任务条优先级 badge 及预留宽度；保留底板 tint、状态图标、标题、跨度标签、拖拽、菜单、Quick Edit 与 VoiceOver 优先级。
- 测试与机器可读性
  - `ToolbarCompositionTests` 29 tests：覆盖模式切换、尺寸、原生标签行、`priorityStatusRow` 禁止、任务条无优先级文本。
  - `PeopleScheduleTests` 30 tests：更新 trailing reservation（`42pt` / `10pt`）。
  - `TaskTagTests` 3 tests：标签拆分、去重与 toggle。
  - `TaskEditorPriorityLayoutVisualTests`：1 test 生成 10 张最终夹具；简约 Popover 夹具尺寸为 `420×680`。

## 真实 App 走查

使用 bundled `DemoKshiftClient` 的最终 macOS Debug App：

| 操作 | 实际结果 |
| --- | --- |
| 点击人员排期任务条 `Schedule launch window` | 打开 anchored Quick Edit Popover；任务条 AX 描述仍含 `P0` 语义，视觉上不再显示 `P0` 文本胶囊。 |
| 简约模式 | Popover 为 regular 420×680，标题、紧凑 Markdown formatting toolbar、描述输入、优先级、状态、负责人、全天/开始/结束、原生标签行与固定 footer 完整可见且无裁切。 |
| 切换详情 | 窗口增长至 680×720；显示完整 Markdown header、formatting toolbar 与大编辑视口；优先级/状态与后续元数据仍可滚动访问。 |
| 打开标签选择器 | 标签行显示蓝点、`#launch +1` 与 chevron；弹出层显示“新建标签”、checkmark 多选 `#launch` / `#review` / `#schedule`、`清除`、`完成`；AX 子控件 identifier 唯一。 |
| 切换回简约 | 草稿内容与已选标签保持不变；模式 radio group 的 AX value 正确切换为“简约”。 |
| 关闭后回到人员排期 | 主窗口仍显示无 P0 胶囊的任务条；未改变任务事实、拖拽或菜单。 |

## AX 审计

由最终 Debug App 的外部 AX tree 捕获（`scripts/audit-macos-accessibility.swift`）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Editor Compact Light | 358 | 76 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs（含 `markdown-format-toolbar`） |
| Editor Detail Light | 366 | 81 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Editor Tag Picker Light | 358 | 72 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| People Schedule Light | 303 | 44 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

审计文件：`ax/editor-compact-light.json`、`ax/editor-detail-light.json`、`ax/editor-tag-picker-light.json`、`ax/people-schedule-light.json`。

## 视觉夹具

`TaskEditorPriorityLayoutVisualTests` 在固定窗口尺寸下渲染最终视图：

- [editor-compact-420x680-light.png](after/fixture/editor-compact-420x680-light.png)
- [editor-compact-420x680-dark.png](after/fixture/editor-compact-420x680-dark.png)
- [editor-compact-420x680-accessibility3.png](after/fixture/editor-compact-420x680-accessibility3.png)
- [editor-detail-680x720-light.png](after/fixture/editor-detail-680x720-light.png)
- [editor-detail-680x720-dark.png](after/fixture/editor-detail-680x720-dark.png)
- [editor-detail-680x720-accessibility3.png](after/fixture/editor-detail-680x720-accessibility3.png)
- [people-schedule-1142-light.png](after/fixture/people-schedule-1142-light.png)
- [people-schedule-940-light.png](after/fixture/people-schedule-940-light.png)
- [people-schedule-1142-dark.png](after/fixture/people-schedule-1142-dark.png)
- [people-schedule-1142-accessibility3.png](after/fixture/people-schedule-1142-accessibility3.png)

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 303（16 skipped，0 failed）；Adapter 6；Swift Testing 7 |
| 完整 suite 内相关测试 | PASS — `ToolbarCompositionTests` 29、`PeopleScheduleTests` 30、`TaskTagTests` 3，全部 0 failures |
| `TaskEditorPriorityLayoutVisualTests` | PASS — 1 test / 10 张最终夹具 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` / `make ios-build` | PASS — 两个 `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 707 rules |
| `python3 scripts/check_docs.py` | PASS — 271 Markdown / 18 JSON / 268 slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 525` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

逐项命令与结果见 [commands/verification-summary.txt](commands/verification-summary.txt)、[commands/swift-test.txt](commands/swift-test.txt)、[commands/visual-tests.txt](commands/visual-tests.txt)、[commands/mac-build.txt](commands/mac-build.txt)、[commands/ios-build.txt](commands/ios-build.txt)。

## 未覆盖与边界

- 真实 PostgreSQL + FFI live 集成未在本轮单独运行；全量 `make swift-test` 中 live FFI 用例按环境跳过。
- iOS 真机触控、VoiceOver 与物理设备 DPI 未人工运行；iOS Simulator Debug build 通过。
- Windows gpui 未运行；本 Issue 只修改共享 SwiftUI 编辑器与人员排期视图。
- 真实 App AX 审计覆盖最终 Light 的 Compact / Detail / Tag Picker / People Schedule 路径；Dark 与 Accessibility 3 由最终视觉夹具覆盖。
- 本次范围限定为人员排期时间轴的任务条 (`PeopleScheduleTaskCapsule`)；未改动其他日历/看板/菜单中的优先级表达方式。
- 不新增或修改 API、schema、Rust、proto 或持久化字段；复用现有 `TaskDraft`、`TaskPriority`、`TaskStatus`、`PeopleScheduleTaskSlice` 与 `task.update`。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-525-task-editor-priority-layout`
- Branch：`issue/525-task-editor-priority-layout`
- Base：`main@0cb23a1f`
- PR：#526
- Evidence：本目录（Before/After、fixture、AX JSON、命令摘要、SHA256SUMS）
- 清理状态：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 的 UX 终态验收和清理批准。
