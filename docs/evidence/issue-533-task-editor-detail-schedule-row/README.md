---
slug: /evidence/issue-533-task-editor-detail-schedule-row
title: Issue #533 — 详情模式合并排期行并调整任务编辑窗口尺寸
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - TaskEditor
  - Popover
  - Schedule
  - macOS
  - HIG
description: 记录详情模式将全天、开始、结束合并到同一水平行，并将详情 Popover 调整为 720×720 的视觉、AX、测试与构建证据。
---

# Issue #533 — 详情模式合并排期行并调整任务编辑窗口尺寸

## 结论

PASS（代码、Spec、结构测试、视觉夹具、真实 App 走查、AX 审计、完整 Swift tests、macOS / iOS Debug build 与治理检查均通过；等待 PR 合并与 `@wyz541` 验收）。

本 Task 响应用户验收反馈：详情模式中「全天」「开始」「结束」占用三行，需要合并为同一水平行，并同步调整详情窗口大小。最终实现为：

- 详情 regular Popover：`720×720`（原 `680×720`）。
- 详情 regular Sheet：`900×760`。
- 简约 Popover：`420×680`、简约 Sheet：`680×720`、compact anchored Popover：`320×520` 保持不变。

## 根因与调整

1. 详情模式此前将全天、开始、结束拆成三行 `LabeledContent`，在 `720` 高的详情编辑器中占用了过多垂直空间，削弱 Markdown 编辑区的聚焦程度。
2. `TaskEditorView` 提取 `allDayControl`、`eventStartControl`、`eventEndControl`，并新增 `detailScheduleRow`：在 regular 详情模式用水平布局排列 `全天 | 开始 | 结束`，以分隔线和垂直中心线建立清晰的组边界。
3. 新增 `usesDetailScheduleRow` 门禁：仅当 `layoutMode == .detail`、非 compact 宽度、非 Accessibility 大字号时启用单行；简约模式与 compact / Accessibility 回退保持原有三行布局，避免控件被挤压。
4. 所有既有 AX identifier 与语义保持稳定：`task-all-day`、`task-event-start`、`task-event-end`、`task-start-date`、`task-due-date`、`task-event-start-time`、`task-event-end-time`、`task-tags-picker`。
5. 详情 regular Popover 宽度从 `680` 调整为 `720`，高度保持 `720`；详情 regular Sheet 保持 `900×760`。同步更新 `UI-EDIT-001`、`QA-UI-019`、`UI-CAL-012`、`UI-PPL-020`、`UI-PPL-025`、`UI-PPL-048`。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 详情模式 light 排期行 | 全天、开始、结束各占一行；[680×720 夹具](before/editor-detail-680x720-light.png) | 同一水平行展示 `全天 / 开始 / 结束`；[720×720 真实 App 截图](after/editor-detail-720x720-light.png) |
| 详情模式非全天 | 时间块日期与时间分散在三行 | 日期 + 24 小时时间 Menu 保持同一行，无裁切；[真实 App 定时态截图](after/editor-detail-720x720-timed-light.png) |
| 详情模式 Dark / Accessibility 3 | 旧尺寸与三行布局 | 保持可读、可点击与完整回退；[Dark 夹具](after/fixture/editor-detail-720x720-dark.png)、[Accessibility 3 夹具](after/fixture/editor-detail-720x720-accessibility3.png) |
| 简约 / compact | 保持三行，Markdown toolbar 可见 | 保持三行且窗口尺寸不变；[compact light 夹具](after/fixture/editor-compact-420x680-light.png) |

## 真实 App 走查

使用当前分支最终 macOS Debug App（DemoKshiftClient，`2026-12-24 09:00` / `Asia/Shanghai`）：

- 打开 `新建任务`，compact/简约 Popover 为 `446×706` 外框（内容 `420×680`），全天、开始、结束为三行。
- 切换到 `详情` 后 Popover 外框变为 `746×746`（内容 `720×720`）。
- 全天态：`task-all-day`、`task-event-start`、`task-event-end` 的 AX 纵坐标均为 `y=677`，位于同一水平行；`task-title`、`task-tags-picker`、`cancel-task`、`save-task` 可达，底部取消/保存完整可见。
- 取消勾选 `全天` 后：`task-all-day`、`task-start-date`、`task-event-start-time`、`task-due-date`、`task-event-end-time` 的 AX 纵坐标均为 `y=677`，日期和 24 小时时间 Menu 同一行且无裁切。
- 窗口尺寸调整只影响详情模式；简约模式与 compact 回退未回归。

## AX 审计

由最终 Debug App 的外部 AX tree 捕获（`scripts/audit-macos-accessibility.swift`）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| 详情 720×720 Light（全天态） | 362 | 79 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

Expected identifiers：`task-title`、`task-detail-schedule-row`、`task-all-day`、`task-event-start`、`task-event-end`、`save-task`。审计文件：[ax/editor-detail-light.json](ax/editor-detail-light.json)。

证据采集时计时态 AX 检查确认 `task-start-date`、`task-event-start-time`、`task-due-date`、`task-event-end-time` 与 `task-all-day` 同一纵坐标；该状态截图见 [after/editor-detail-720x720-timed-light.png](after/editor-detail-720x720-timed-light.png)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test`（sanitized KSHIFT env） | PASS — FFI 5；Core 316（17 skipped，0 failures）；Adapter 11；Swift Testing 7 |
| `ToolbarCompositionTests`（包含尺寸与排期行结构断言） | PASS — 29 tests / 0 failures |
| `TaskEditorPriorityLayoutVisualTests`（`KSHIFT_TASK_EDITOR_VISUAL_DIR`） | PASS — 1 test / 0 failures；11 张最终夹具 |
| `make mac-build` | PASS — `** BUILD SUCCEEDED **` |
| `make ios-build` | PASS — `** BUILD SUCCEEDED **` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 712 rules |
| `python3 scripts/check_docs.py` | PASS — 273 Markdown / 18 JSON / 270 unique slugs（新增证据 README 后复跑） |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 533` | PASS — 1 subject / 0 errors / 0 warnings |
| `git diff --check` | PASS |

逐项命令与结果见 [commands/verification-summary.txt](commands/verification-summary.txt)、[commands/swift-test.txt](commands/swift-test.txt)、[commands/macos-build.txt](commands/macos-build.txt)、[commands/ios-build.txt](commands/ios-build.txt)、[commands/visual-tests.txt](commands/visual-tests.txt)。

## 夹具清单

[after/fixture](after/fixture/) 归档 11 张最终 SwiftUI 渲染夹具：

- 详情 `720×720`：Light、Dark、Accessibility 3、timed Light。
- 简约 / compact `420×680`：Light、Dark、Accessibility 3。
- People Schedule：`1142` Light / Dark / Accessibility 3、`940` Light。

## 未覆盖与边界

- 不修改 API、proto、Rust、FFI、schema、持久化模型或任务数据契约；仅调整 `TaskEditorView` 布局、窗口尺寸与测试/文档。
- 未在 iOS 真机或系统级 Dark / Accessibility 3 重复捕获该详情 Popover 场景；iOS Simulator Debug build 通过，Dark / Accessibility 3 由渲染夹具覆盖。
- 真实 PostgreSQL + FFI live 集成未在本轮单独运行；完整 `make swift-test` 中环境门禁用例按预期跳过。
- Windows gpui 不受影响；未运行。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-533-task-editor-detail-schedule-row`
- Branch：`issue/533-task-editor-detail-schedule-row`
- Base：`origin/main@9a7c4091`（随后同步 #532 merge 后重建最终验收 App）
- Issue：#533
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
