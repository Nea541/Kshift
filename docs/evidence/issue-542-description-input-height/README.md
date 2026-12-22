---
slug: /evidence/issue-542-description-input-height
title: Issue #542 — 增加任务编辑器简约模式描述输入高度
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - TaskEditor
  - Markdown
  - 描述输入
  - HIG
description: 记录简约模式描述输入视口从 64pt/96pt 提升到 120pt/144pt 的 Before/After、夹具、真实 App、AX 和构建证据。
---

# Issue #542 — 增加任务编辑器简约模式描述输入高度

## 结论

PASS（代码、Spec、结构/视觉测试、真实 App、AX 审计、完整 Swift tests、macOS / iOS Debug build 与治理检查均通过；等待 PR 合并与 `@wyz541` 验收）。

本 Task 响应用户验收反馈：简约模式下 Markdown 描述输入区域过矮，需要增加输入高度，同时保留 toolbar 与既有元数据布局。

## 根因与调整

1. 简约模式此前 Popover 的 Markdown pane 高度为 `64pt`，regular Sheet 为 `96pt`，在 420pt Popover 中只显示两三行，难以随手记与输入简单待办。
2. `TaskEditorView.popoverFormContent` 将 regular 简约 pane 提升到 `120pt`；`compactSheetContent` 将 regular 简约 pane 提升到 `144pt`。
3. Compact 宽度（`isCompactWidth`）继续保留 Popover `64pt` / Sheet `96pt` 的紧凑视口；详情模式 Popover `280pt` / Sheet `448pt`、compact 详情 `220pt` / `360pt` 均不变。
4. 窗口尺寸保持 `420×680`（简约 Popover）、`720×720`（详情 Popover）、`680×720`（简约 Sheet）、`900×760`（详情 Sheet）；toolbar、优先级/状态/负责人/排期/标签行与 footer 保持原有顺序和对齐。
5. 同步更新 `UI-EDIT-001`、`QA-UI-019`、`UI-PPL-020`、`UI-PPL-025`、`UI-PPL-048`，并增加 regular 简约 Sheet 视觉夹具。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| Regular 简约 Popover 描述输入 | `64pt` pane，输入区较矮；[Before 真实 App](before/simple-description-64pt.png) | `120pt` pane，Markdown toolbar 可见且有充足输入空间；[After 真实 App](after/simple-description-120pt-real.png) |
| Regular 简约 Sheet | `96pt` pane | `144pt` pane；[Final Sheet 夹具](after/fixture/editor-simple-sheet-680x720-light.png) |
| Timed / all-day | #535 单行排期与 `1h30min` 标识 | 保持单行排期与时长标识，无裁切；[timed 夹具](after/fixture/editor-compact-420x680-timed-light.png)、[all-day 夹具](after/fixture/editor-compact-420x680-light.png) |
| Detail / Accessibility 3 | 既有视口与回退 | 保持不变；见 [after/fixture](after/fixture/) |

## 真实 App 走查

- 启动当前分支 macOS Debug App（DemoKshiftClient，`2026-12-24 09:00` / `Asia/Shanghai`），打开 `+ 新建任务`。
- Popover 外框保持 `446×706`（内容 `420×680`）；简约描述区域明显增高，AX 内部 `AXTextArea` 为 `364×104`（pane 配置 `120pt`）。
- Markdown formatting toolbar 仍完整显示；优先级、状态、负责人、全天/开始/结束与标签行均在同一表单内，footer 的取消/保存完整可见。
- 切换到详情仍为 `720×720` 内容尺寸，描述大视口不回退。

## AX 审计

由最终 Debug App 的外部 AX tree 捕获（`scripts/audit-macos-accessibility.swift`）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| 简约新建任务（描述 pane 120pt） | 352 | 72 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

Expected identifiers：`task-title`、`task-detail-schedule-row`、`task-all-day`、`task-event-start`、`task-event-end`、`save-task`。审计文件：[ax/editor-simple-light.json](ax/editor-simple-light.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test`（sanitized KSHIFT env） | PASS — FFI 5；Core 317（17 skipped，0 failures）；Adapter 11；Swift Testing 7 |
| `ToolbarCompositionTests` | PASS — 29 tests / 0 failures（包含 `paneHeight` 结构断言） |
| `TaskEditorPriorityLayoutVisualTests` | PASS — 1 test / 0 failures；13 张最终夹具（含 regular 简约 Sheet） |
| `make mac-build` | PASS — `** BUILD SUCCEEDED **` |
| `make ios-build` | PASS — `** BUILD SUCCEEDED **` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 712 rules |
| `python3 scripts/check_docs.py` | PASS — 276 Markdown / 18 JSON / 273 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 542` | PASS — 1 subject / 0 errors / 0 warnings |
| `git diff --check` | PASS |

## 边界

- 不修改 API、proto、Rust、FFI、schema 或持久化模型。
- Compact 宽度与 Accessibility 大字号保持既有紧凑视口；未在 iOS 真机重复捕获，iOS Simulator Debug build 通过。
- 真实 PostgreSQL + FFI live 集成未单独运行；完整 `make swift-test` 中环境门禁用例按预期跳过。
- 提醒、循环等能力由 Feature #536 跟踪，本 PR 不包含。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-542-description-input-height`
- Branch：`issue/542-description-input-height`
- Base：`origin/main@6087f1c2`
- Issue：#542
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
