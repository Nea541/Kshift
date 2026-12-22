---
slug: /evidence/issue-535-simple-schedule-duration
title: Issue #535 — 简约模式合并排期行并显示紧凑时长
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - TaskEditor
  - Schedule
  - Duration
  - macOS
  - HIG
description: 记录简约与详情模式共用单行排期、移除开始/结束文字标签、在起止时间之间显示 30min/1h/1h30min 的视觉、AX、测试与构建证据。
---

# Issue #535 — 简约模式合并排期行并显示紧凑时长

## 结论

PASS（代码、Spec、结构测试、时长策略测试、视觉夹具、真实 App 走查、AX 审计、完整 Swift tests、macOS / iOS Debug build 与治理检查均通过；等待 PR 合并与 `@wyz541` 验收）。

本 Task 响应用户验收反馈：简约模式下的「全天 / 开始 / 结束」也应放在一行；同一行不显示“开始 / 结束”文字标签，而在开始与结束时间之间显示 `30min`、`1h`、`1h30min` 等紧凑时长标识。

## 根因与调整

1. 上一版只有详情模式 regular width 使用单行排期，简约模式仍保留三行，且详情行使用“开始”“结束”文字标签与分隔线，信息密度与视觉节奏不一致。
2. `usesInlineScheduleRow` 改为只受 `!isCompactWidth && !dynamicTypeSize.isAccessibilitySize` 约束：regular width 下简约与详情共用同一 `inlineScheduleRow`；compact 宽度或 Accessibility 大字号仍回退为三行带标签的排期行。
3. 单行排期只保留 `全天` 标签与原生 checkbox，随后直接排列开始控件、时长/方向标识、结束控件；不再渲染“开始”“结束”文字标签。每个开始/结束子控件仍保留自己的可访问标签与既有 AX identifier。
4. 非全天时在开始与结束之间显示只读紧凑时长，例如 `30min`、`1h`、`1h30min`；可见文本采用次级色等宽数字，VoiceOver 的 accessible value 使用完整中文时长（如 `1 小时 30 分钟`），identifier 为 `task-event-duration`。全天时使用克制的 `arrow.right` 分隔起止日期。
5. 新增 `PlannerCalendarTimeLayout.compactDurationLabel(minutes:)`，现有 `durationLabel(minutes:)` 完整中文格式不变，结束时间下拉菜单仍使用完整时长帮助理解。
6. 窗口尺寸保持不变：简约 `420×680`、详情 `720×720`、compact anchored `320×520`；compact 宽度与 Accessibility 3 的垂直回退也保持不变。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 简约模式全天排期 | 全天、开始、结束为三行；[Before 简约三行](before/simple-three-rows-420x680.png) | 全天、开始日期、结束日期在同一行，以方向分隔符连接；[真实 App 截图](after/simple-allday-real.png) |
| 简约模式非全天排期 | 三行且无行内时长；[Before 简约三行](before/simple-three-rows-420x680.png) | 开始日期/时间、`1h30min`、结束日期/时间保持一行且无裁切；[真实 App 截图](after/simple-timed-1h30-real.png) |
| 详情模式非全天排期 | 含“开始 / 结束”文字标签与两个分隔线；[Before 详情标签](before/detail-start-end-labels-720x720.png) | 同一 `inlineScheduleRow`，显示 `1h30min`，无重复文字标签；[真实 App 截图](after/detail-timed-1h30-real.png) |
| Light / Dark / Accessibility 3 | 旧夹具只有详情单行 | 12 张最终夹具覆盖简约/详情、Light/Dark/Accessibility 3 与 timed 状态；见 [after/fixture](after/fixture/) |

## 真实 App 走查

使用当前分支 macOS Debug App（DemoKshiftClient，`2026-12-24 09:00` / `Asia/Shanghai`，外层 Popover `446×706` / 内容 `420×680`）：

- 新建任务（简约、全天）：`task-all-day`、`task-start-date`、`task-due-date` 的 AX 横坐标为同一行（`y=430`），日期之间显示轻量箭头，无“开始 / 结束”文字标签；行末标签行仍保持完整。
- 取消勾选全天：`task-all-day`、`task-start-date`、`task-event-start-time`、`task-due-date`、`task-event-end-time` 仍全部位于 `y=430`；默认 60 分钟时显示 `1h`。
- 在结束时间 Menu 选择 `18:30 · 1 小时 30 分钟` 后，简约行显示 `2026/12/24 17:00 ⌃⌄ 1h30min 2026/12/24 18:30 ⌃⌄`，无裁切、无重叠、无换行。
- 切换到详情：Popover 外框为 `746×746`（内容 `720×720`），同一行控件纵坐标为 `y=678`，`1h30min` 正常显示。
- `editor-compact-420x680-accessibility3.png` 仍显示三行带标签的排期回退；紧凑宽度下不压缩控件。

## AX 审计

由最终 Debug App 的外部 AX tree 在简约 timed `1h30min` 状态捕获（`scripts/audit-macos-accessibility.swift`）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| 简约 timed 1h30min | 355 | 74 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

Expected identifiers：`task-title`、`task-detail-schedule-row`、`task-all-day`、`task-event-start`、`task-event-end`、`task-event-duration`、`save-task`。审计文件：[ax/editor-compact-timed-light.json](ax/editor-compact-timed-light.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test`（sanitized KSHIFT env） | PASS — FFI 5；Core 317（17 skipped，0 failures）；Adapter 11；Swift Testing 7 |
| `ToolbarCompositionTests` | PASS — 29 tests / 0 failures（包含 inline schedule row 与 compact/Accessibility 回退结构断言） |
| `CalendarTimeBlockTests` | PASS — 11 tests / 0 failures（包含 `30min` / `1h` / `1h30min` / `2h30min`） |
| `TaskEditorPriorityLayoutVisualTests` | PASS — 1 test / 0 failures；12 张最终夹具 |
| `make mac-build` | PASS — `** BUILD SUCCEEDED **` |
| `make ios-build` | PASS — `** BUILD SUCCEEDED **` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 712 rules |
| `python3 scripts/check_docs.py` | PASS — 275 Markdown / 18 JSON / 272 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 535` | PASS — 1 subject / 0 errors / 0 warnings |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 536` | PASS — Feature #536 / 4 native sub-issues / 0 errors / 0 warnings |
| `git diff --check` | PASS |

逐项命令与结果见 [commands/verification-summary.txt](commands/verification-summary.txt)、[commands/swift-test.txt](commands/swift-test.txt)、[commands/macos-build.txt](commands/macos-build.txt)、[commands/ios-build.txt](commands/ios-build.txt)、[commands/visual-tests.txt](commands/visual-tests.txt)。

## 夹具清单

[after/fixture](after/fixture/) 归档 12 张最终 SwiftUI 渲染夹具：

- 简约 / compact `420×680`：all-day Light、timed Dark、timed Light、timed Accessibility 3。
- 详情 `720×720`：all-day Light、timed Dark、all-day Accessibility 3、timed Light。
- People Schedule：`1142` Light / Dark / Accessibility 3、`940` Light。

## 未覆盖与边界

- 不修改 API、proto、Rust、FFI、schema、持久化模型或任务数据契约；仅调整共享 SwiftUI 排期呈现、时长格式与测试/文档。
- 未在 iOS 真机或系统级 Dark / Accessibility 3 重复捕获该排期行；iOS Simulator Debug build 通过，Dark / Accessibility 3 由渲染夹具覆盖。
- 真实 PostgreSQL + FFI live 集成未在本轮单独运行；完整 `make swift-test` 中环境门禁用例按预期跳过。
- Windows gpui 不受影响；未运行。
- 提醒、定时与循环能力属于独立 Feature #536，已拆 Delivery Task #538 / #539 与 Acceptance #540，当前 PR 不伪造这些能力。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-535-simple-schedule-duration`
- Branch：`issue/535-simple-schedule-duration`
- Base：`origin/main@e1194a24`
- Issue：#535
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
