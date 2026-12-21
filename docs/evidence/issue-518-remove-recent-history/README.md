---
slug: /evidence/issue-518-remove-recent-history
title: Issue #518 — 移除任务编辑器内联最近历史摘要
type: evidence
status: review
updated: "2026-12-21"
owner: "@wyz541"
keywords:
  - Task Editor
  - Popover
  - History
  - HIG
description: 记录移除任务编辑器 Popover / Sheet 内联最近历史摘要，并保留显式任务历史入口的真实 App、AX 与测试证据。
---

# Issue #518 — 移除任务编辑器内联最近历史摘要

## 结论

PASS（实现、真实 App、AX、全量 Swift tests、macOS / iOS Debug build 与静态门禁已通过；等待 PR 合并和 UX 终态验收）。

`TaskEditorView` 的 Popover 与 Sheet 表单不再渲染 `最近历史` Section 或 `task-detail-history-summary`。完整任务历史继续只通过 regular Sheet footer 的显式「历史」按钮和 Task History Popover 访问。

## 根因与修正

- 根因：`taskEditorForm` 在 `draft.taskID != nil` 且有最近历史时无条件追加 `Section("最近历史")`。该表单同时被 Popover 与 Sheet 复用，导致日历快速编辑底部再次出现已要求删除的摘要。
- 修正：
  - 删除 `taskEditorForm` 中的 `最近历史` Section、`task-detail-history-summary` 和 `recentHistoryText` 辅助属性。
  - 保留 Sheet footer 的 `task-history-button`、`taskHistoryPopover`、空态文案与完整历史条目。
  - 移除任务历史条目上重复出现的 `task-history-<entry-id>` AX identifier；历史条目仍以可读文本暴露，显式入口 `task-history-button` 保持不变，AX audit 无重复标识。
  - 更新 `docs/specs/ui.md` 的 `UI-EDIT-001`、`QA-UI-019` 与 `ToolbarCompositionTests` 结构回归测试。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 用户反馈的最近历史摘要 | ![User recent history](before/user-recent-history.png) | ![Popover bottom without recent history](after/popover-bottom-no-recent-history.png) |
| 真实 App · 日历编辑 Popover 底部 | ![Popover recent history repro](before/popover-recent-history-repro.png) | 见下方 Light / Dark / AX3 After |
| 暗色模式 · Popover 底部 | 同 Before | ![Dark popover bottom](after/popover-bottom-no-recent-history-dark.png) |
| Accessibility 3 · Popover 底部 | 同 Before | ![AX3 popover bottom](after/popover-bottom-no-recent-history-ax3.png) |
| 任务详情 Sheet · 保留显式历史按钮 | — | ![Sheet with explicit history button](after/sheet-with-explicit-history-button.png) |
| 点击「历史」 · Task History Popover | — | ![Task history popover still works](after/sheet-history-popover-still-works.png) |

After 截图来自真实 PostgreSQL + FFI Debug App、`KSHIFT_NOW=2026-12-19T02:00:00Z`（Asia/Shanghai 10:00）、项目 `Calendar Time Blocks` Revision 12，由 `screencapture -l` 捕获 Kshift 窗口组。

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| 三日视图 · 单击 `VoiceOver` 时间块 | 打开 anchored 编辑 Popover；滚动到底部后以 `标签` 结束，不再出现 `最近历史` 或 `创建任务 VoiceOver · Mia Chen`。 |
| Light / Dark / Accessibility 3 | 三套模式下均可滚动到底部；AX 状态均确认 `hasRecentHistory=false`、`hasSummary=false`，无裁切或重复 identifier。 |
| 日视图 · 打开 `VoiceOver` 详情 Sheet | 简约表单无内联历史块；footer 仍有 `历史`、`复制`、`删除`、`取消`、`保存`。 |
| 点击 Sheet footer 「历史」 | Task History Popover 正常显示 `任务历史` 与 `创建任务 VoiceOver / Mia Chen / revision 3` 记录；无数据或权限回归。 |

## AX 与真实渲染审计

| 审计 | 元素数 | 结果 |
| --- | ---: | --- |
| 日历 VoiceOver 编辑 Popover | 403 | PASS — 0 issues / 0 duplicate identifiers |
| 任务详情 Sheet + Task History Popover | 450 | PASS — 0 issues / 0 duplicate identifiers |

Audit 文件：[voiceover-edit-popover.json](ax/voiceover-edit-popover.json)、[sheet-history-popover.json](ax/sheet-history-popover.json)。真实 App 状态检查见 [absence-check.txt](commands/absence-check.txt)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT ... KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 290 passed / 13 skipped / 0 failed；Adapter 6；Swift Testing 7 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 705 unique rule IDs |
| `python3 scripts/check_docs.py` | PASS — 268 Markdown / 18 JSON / 265 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 518` | PASS — 0 errors / 0 warnings |
| 真实 App AX audit | PASS — 403 / 450 元素，全部 0 issues / 0 duplicate identifiers |

## 环境说明与未运行项

- 真实 App 使用现有验收 scratch `/Users/wyz/workspace/scratch/kshift-timeblock-acceptance-20261219-191903-46581` 与本地 `kshift-server`（`https://localhost:57810`），未写入新的测试数据。
- iOS 真机触控、VoiceOver 与物理设备 DPI 未人工运行；iOS Simulator Debug build 通过。
- Worktree 与 branch 暂保留，等待 PR 合并及 `@wyz541` UX 终态验收后再按 #518 清理批准流程处理。
