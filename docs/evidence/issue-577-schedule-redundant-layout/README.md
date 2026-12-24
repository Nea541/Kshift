---
slug: /evidence/issue-577-schedule-redundant-layout
title: Issue #577 — 负荷矩阵顶部留白与结束时间菜单冗余时长
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - PeopleSchedule
  - Workload Matrix
  - TaskEditor
  - End Time Menu
  - HIG
  - macOS
  - iOS
description: 修复负荷矩阵顶部空白区域及结束时间下拉菜单重复显示时长的问题，归档 Before/After、Light/Dark/Accessibility 3、AX audit 与构建测试证据。
---

# Issue #577 — 负荷矩阵顶部留白与结束时间菜单冗余时长

## 结论

PASS（Swift tests、视觉夹具、macOS / iOS Debug build、R0 与真实 App 外部 AX audit 通过；PR 待审）。本次修复两项明确冗余：

1. 负荷矩阵的双向 ScrollView 显式固定 `topLeading` 锚点，并按内容尺寸禁用垂直回弹；少量人员或高视口时，矩阵表头立即贴齐排期 toolbar 下缘，不再在顶部留出空白。
2. 结束时间 Menu 行只显示目标 `HH:mm` 时间，不再追加 `· 1h15m` / `· 1h30m` 等重复时长；开始/结束之间的只读紧凑时长标识、15 分钟步进、当前值置顶与完整 AX 时长均保持不变。

## Before / After

| 问题 | Before | After |
| --- | --- | --- |
| 负荷矩阵顶部留白 | [用户复现截图](before/schedule-matrix-top-blank.png) | [当前 Debug App 修复后](after/schedule-matrix-top-aligned-light.png) |
| 结束时间菜单重复时长 | [用户复现截图](before/end-time-menu-duration-suffix.png) | [当前 Debug App 原生菜单：仅 HH:mm](after/end-time-menu-time-only-light.png) |

补充的高分辨率视觉夹具：

- 负荷矩阵 Light：[schedule-matrix-short-list-1210x613-light.png](after/visual-fixtures/schedule-matrix-short-list-1210x613-light.png)
- 负荷矩阵 Dark：[schedule-matrix-short-list-1210x613-dark.png](after/visual-fixtures/schedule-matrix-short-list-1210x613-dark.png)
- 负荷矩阵 Accessibility 3：[schedule-matrix-short-list-1210x613-accessibility3.png](after/visual-fixtures/schedule-matrix-short-list-1210x613-accessibility3.png)
- Task Editor 简约/详情、Light/Dark/Accessibility 3 与 timed/all-day 夹具位于 [after/visual-fixtures](after/visual-fixtures/)。

矩阵视觉测试额外执行像素几何断言：在 1210×613、仅一条任务/两人的短列表场景中，搜索 toolbar 下方首条深色内容行必须出现在逻辑 Y ≤ 140pt，防止表头再次被顶部空白推下。

## 自动化与构建证据

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 完整 Swift tests | KshiftCoreTests 358 executed / 17 skipped / 0 failures；KshiftAdapterBoundaryTests 20 executed / 0 failures | [commands/swift-test.txt](commands/swift-test.txt) |
| Task Editor / 人员排期视觉夹具 | 1 test / 0 failures，含矩阵短列表 Light / Dark / Accessibility 3 与像素对齐断言 | [commands/visual-fixtures.txt](commands/visual-fixtures.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [commands/macos-build.txt](commands/macos-build.txt) |
| iOS Simulator Debug build | `** BUILD SUCCEEDED **` | [commands/ios-build.txt](commands/ios-build.txt) |
| R0 | `R0 checks passed` | [commands/check-r0.txt](commands/check-r0.txt) |
| Issue 关系审计 | `PASS #577`，0 error / 0 warning | [commands/issue-relations.txt](commands/issue-relations.txt) |
| Worktree 审计 | 32 task worktrees，1 active #577（本 Issue），expected 32 match | [commands/worktree-audit.txt](commands/worktree-audit.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [commands/capability-catalog.txt](commands/capability-catalog.txt) |
| UI / platform boundary | 2 platforms / 81 mappings / 15 exceptions | [commands/platform-boundaries.txt](commands/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / 15 command variants / 55 client methods / 62 FFI symbols | [commands/reverse-coverage.txt](commands/reverse-coverage.txt) |
| 外部 AX audit（负荷矩阵） | `audit_passed=true`，337 elements，60 interactive，0 issues，0 duplicate IDs | [ax/macos-schedule-matrix-audit.json](ax/macos-schedule-matrix-audit.json) |
| 外部 AX audit（Task Editor） | `audit_passed=true`，416 elements，99 interactive，0 issues，0 duplicate IDs | [ax/macos-task-editor-audit.json](ax/macos-task-editor-audit.json) |

实际 App 验证：

- 运行当前 Issue #577 Worktree 的 macOS Debug App，Demo fixture 使用 `KSHIFT_INITIAL_VIEW_MODE=people_schedule` 与 `KSHIFT_RESET_PLANNER_VIEW_STATE=1`。
- 切换 `负荷矩阵` 后，矩阵表头立即贴齐 toolbar 下缘；截图与 AX tree 均无额外顶部空白。
- 打开带 `09:00 / 1h30m` 时间块的 `Ship brief` Task Editor；结束时间菜单选项为 `10:30`、`10:45`、`11:00` …，AX tree 同时确认菜单项不含 `· 1h30m`，而 `task-event-duration` 与 `task-event-end-time` 的 accessible value 仍保留完整中文时长。

## 变更范围

- `PeopleScheduleView.scheduleLoadMatrix`：增加 `.defaultScrollAnchor(.topLeading)` 与 `.scrollBounceBehavior(.basedOnSize)`。
- `TaskEditorView.eventTimeMenu(.end)`：结束菜单标题改为纯目标时间 `HH:mm`，移除菜单行的紧凑时长拼接；保留内联 duration marker 与 accessible duration。
- 更新 `UI-PPL-049`、`UI-EDIT-001`、`UI-CAL-012`、`QA-UI-012`、`QA-UI-019`。
- 更新 `ToolbarCompositionTests` 与 `TaskEditorPriorityLayoutVisualTests`，新增短列表高视口矩阵像素几何断言。

## 边界与未覆盖

- GitHub Release `v0.4.0` 早于本 Issue；本次修复尚未合并到 `main`，也尚未发布新的 patch Release，因此当前官方 Release 仍不包含本修复。验证使用本 Worktree 的 Debug App（`Kshift Dev`）。
- 不修改任务数据模型、Workspace 权限、服务器合同或 `time_block` 持久化格式。
- 不处理 Task Editor 内联时长标识本身；用户指向的菜单重复时长已移除，内联 `1h30m` 按 `UI-CAL-012` 保留。
