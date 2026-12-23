---
slug: /evidence/issue-556-compact-duration-menu
title: Issue #556 — 紧凑时长 1h30m 与结束时间菜单格式修正
type: evidence
status: review
updated: "2026-12-23"
owner: "@wyz541"
keywords:
  - Time Picker
  - Compact Duration
  - Task Editor
  - Apple Calendar
  - HIG
description: 记录任务编辑器将紧凑时长统一为 1h30m 格式，并同步结束时间菜单可见选项、保留中文无障碍朗读的修复证据。
---

# Issue #556 — 紧凑时长 1h30m 与结束时间菜单格式修正

## 结论

PASS（实现、聚焦/完整 Swift tests、macOS/iOS Debug build、真实 App 走查、AX audit 与静态门禁均通过；等待 PR 合并与 `@wyz541` UX 终态验收）。

排期行的紧凑时长现在显示为 `1h30m`，结束时间菜单当前项显示 `10:30 · 1h30m`，不再出现冗长的 `10:30 · 1 小时 30 分钟`。VoiceOver 仍朗读完整中文时长。

## 根因与修正

- **根因**：`PlannerCalendarTimeLayout.compactDurationLabel` 使用 `min` 后缀，导致 `1h30min`；`TaskEditorView.eventTimeMenu` 的结束时间菜单直接复用完整中文 `durationLabel`。
- **修正**：
  - `compactDurationLabel` 改为 `h` / `m` 紧凑格式：`30m`、`1h`、`1h30m`、`2h30m`。
  - 结束时间菜单可见标题改用 `compactDurationLabel`，输出 `目标时间 · 紧凑时长`。
  - `PlannerCalendarTravelBadge` 的紧凑态统一复用 `compactDurationLabel`，避免多处格式漂移。
  - 排期行 `task-event-duration` 与结束时间控件的 accessibility value 继续使用完整中文 `durationLabel`。
- **同步文档**：更新 `docs/specs/ui.md` 的 `UI-EDIT-001`、`QA-UI-019`、`UI-CAL-012`、`QA-UI-030`。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 结束时间菜单 | 当前项显示 `10:30 · 1 小时 30 分钟`：[Before](before/end-menu-chinese-duration.png) | 当前项显示 `10:30 · 1h30m`，后续 `10:45 · 1h45m`、`11:00 · 2h`：[After](after/end-menu-current-first-compact.png) |
| 排期行 | 中间标识显示 `1h30min` | 中间标识显示 `1h30m`：[Schedule Row](after/schedule-row-compact-duration.png) |

Before 截图来自 Issue #554 修复后的真实 App 记录（用户确认该可见中文格式为“效果错误”）；After 截图来自本工作树 Debug App，使用 bundled `DemoKshiftClient` 打开 `Ship brief`（`09:00–10:30`）。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `swift test --filter 'CalendarTimeBlockTests|ToolbarCompositionTests'` | PASS — 45 tests / 0 failures |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN swift test` | PASS — 完整 Swift suites，0 failures |
| macOS Debug build | PASS — `BUILD SUCCEEDED` |
| iOS Simulator Debug build | PASS — `BUILD SUCCEEDED` |
| 真实 App 排期行 | PASS — `1h30m` |
| 真实 App 结束时间菜单 | PASS — 当前项 `10:30 · 1h30m`，随后 `10:45 · 1h45m`、`11:00 · 2h` |
| VoiceOver value | PASS — `10:30，1 小时 30 分钟` |
| AX audit | PASS — 445 elements / 0 issues / 0 missing / 0 duplicate |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 741 unique rules |
| `python3 scripts/check_docs.py` | PASS — 283 Markdown / 18 JSON / 280 slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 62 FFI symbols |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `git diff --check` | PASS |

命令与真实 App 观察摘要：[verification-summary.txt](commands/verification-summary.txt)；结束菜单 AX 原文：[end-menu-ax.txt](commands/end-menu-ax.txt)；AX 审计：[task-editor-compact-duration.json](ax/task-editor-compact-duration.json)。

## 未覆盖与边界

- iOS 真机触控与 VoiceOver 菜单朗读未人工运行；iOS Simulator Debug build 与共享 SwiftUI/Policy 测试通过。
- 真实 App 走查使用 macOS Debug App 与 Demo 数据；不依赖 PostgreSQL/FFI 服务，不修改真实用户任务。
- 未修改 `kshift.v1`、API、proto、JSON Schema、服务端或持久化字段；未新增 capability catalog 映射。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-556-compact-duration-menu`
- Branch：`issue/556-compact-duration-menu`
- Base：`origin/main@3a960059`
- 清理状态：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` UX 终态验收；未删除任何 Worktree 或 branch。
