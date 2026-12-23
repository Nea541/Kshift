---
slug: /evidence/issue-554-time-picker-15min-current
title: Issue #554 — 时间下拉 15 分钟刻度与当前值优先定位
type: evidence
status: review
updated: "2026-12-23"
owner: "@wyz541"
keywords:
  - Time Picker
  - 15 Minutes
  - Task Editor
  - Apple Calendar
  - HIG
description: 记录任务编辑器开始/结束时间菜单改为 15 分钟刻度，并在打开时优先显示当前设置值的实现、视觉与验证证据。
---

# Issue #554 — 时间下拉 15 分钟刻度与当前值优先定位

## 结论

PASS（实现、Policy/结构测试、完整 Swift tests、macOS / iOS Debug build、真实 App 菜单走查、AX audit 与静态门禁均通过；等待 PR 合并与 `@wyz541` UX 终态验收）。

任务编辑器的时间菜单现在以 15 分钟为刻度，打开时把当前设置值放在第一项并勾选，不再总是从 `00:00` 或最短时长开始；已有非整 15 分钟历史值仍保留并可选。

## 根因与修正

- **根因**：`TaskEventSchedulePolicy.startTimeStep = 30` 与 `suggestedDurations` 的 30 分钟步进使选项只有 48 个；`startTimeOptions` / `endDurationOptions` 始终按升序返回，SwiftUI 原生 `Menu` 因此从 `00:00` 或 `30min` 开始，当前 `09:00` / `1h30min` 位于列表中部。
- **修正**：
  - 开始时间选项改为 96 个 15 分钟刻度：`00:00 / 00:15 / … / 23:45`；结束时长选项改为 96 个：`15min / 30min / … / 24h`。
  - `startTimeOptions` 与 `endDurationOptions` 在提供当前值时，以当前值为起点旋转排序：当前值第一，后续值顺延，末尾回绕较早值；无当前值时仍保持升序。
  - 当前值不是 15 分钟网格（例如历史 `607` 分钟 / `77` 分钟）时，原值插入列表并排在第一项，不静默改写。
  - `TaskEditorView.eventTimeMenu` 继续把 `currentStartMinute` / `currentDuration` 传入 Policy，由原生 Menu 消费新的优先顺序；AX identifier、标签和 checkmark 当前值语义保持不变。
- **同步文档**：更新 `docs/specs/ui.md` 的 `UI-EDIT-001`、`UI-CAL-012`、`QA-UI-019`、`QA-UI-030`，明确 15 分钟刻度、当前值置顶与回绕规则。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 09:00 开始时间菜单 | 从 `00:00` 开始，30 分钟步进，需滚动寻找当前值：[Before](before/time-dropdown-00-30.png) | 当前 `09:00` 勾选置顶，随后 `09:15 / 09:30 / 09:45 …`：[Start Menu](after/start-menu-current-first-15min.png) |
| 1h30min 结束菜单 | 从最短时长开始，当前 `1h30min` 位于列表中部 | 当前 `10:30 · 1 小时 30 分钟` 勾选置顶，随后 `10:45 · 1 小时 45 分钟`、`11:00 · 2 小时 …`：[End Menu](after/end-menu-current-first-15min.png) |

Before 截图来自用户提供的当前界面；After 截图来自本工作树 Debug App，使用 bundled `DemoKshiftClient` 打开任务 `Ship brief`（`09:00–10:30`，`1h30min`）的真实 TaskEditor Popover。

## 正确性与边界

- `startTimeOptions()`：96 项，`0...1425`，全部 `% 15 == 0`。
- `startTimeOptions(includingMinute: 615)`：仍是 96 项，首项 `615`（`10:15`），末尾回绕到 `600`（`10:00`）。
- `startTimeOptions(includingMinute: 607)`：97 项，历史值 `607` 插入并置顶，不丢弃原值。
- `endDurationOptions()`：96 项，`15...1440`，全部 `% 15 == 0`。
- `endDurationOptions(includingMinutes: 75)`：96 项，首项 `75`（`1h15min`），末尾回绕到 `60`。
- `endDurationOptions(includingMinutes: 77)`：97 项，历史值 `77` 保留并置顶。
- 跨午夜、结束晚于开始、15–1440 分钟范围校验、`task.update` 与 save/reopen round-trip 保持原合同。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `swift test --filter 'CalendarTimeBlockTests|ToolbarCompositionTests'` | PASS — 45 tests，0 failures |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN swift test` | PASS — FFI 5 / Core 354（17 skipped）/ Adapter 16 / Swift Testing 7 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| 真实 App 开始菜单 | PASS — `09:00` 勾选置顶，后续 15 分钟刻度可见 |
| 真实 App 结束菜单 | PASS — `10:30 · 1 小时 30 分钟` 勾选置顶，后续 15 分钟时长可见 |
| AX audit | PASS — 448 elements / 0 issues / 0 missing / 0 duplicate |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 741 unique rules |
| `python3 scripts/check_docs.py` | PASS — 283 Markdown / 18 JSON / 280 slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 62 FFI symbols |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 554` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

命令与真实 App 观察摘要：[verification-summary.txt](commands/verification-summary.txt)；AX 结果：[task-editor-time-menus.json](ax/task-editor-time-menus.json)。

## 未覆盖与边界

- iOS Simulator Debug build 通过；iOS 真机指针/触控与 VoiceOver 菜单滚动未人工运行。
- 真实 App 菜单走查使用 macOS Debug App 与 Demo 数据；不依赖 PostgreSQL/FFI 服务，不改变真实用户任务。
- 未修改 `kshift.v1`、API、proto、JSON Schema、服务端或持久化字段；未新增 capability catalog 映射。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-554-time-picker-15min-current`
- Branch：`issue/554-time-picker-15min-current`
- Base：`origin/main@5536f2f5`
- 清理状态：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` UX 终态验收；未删除任何 Worktree 或 branch。
