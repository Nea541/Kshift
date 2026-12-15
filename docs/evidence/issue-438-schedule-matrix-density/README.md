---
slug: /evidence/issue-438-schedule-matrix-density
title: Issue #438 — Compact macOS Schedule Load Matrix
type: evidence
status: review
updated: "2026-12-15"
owner: "@wyz541"
keywords:
  - People Schedule
  - Load Matrix
  - Density
  - SwiftUI
  - macOS
  - Accessibility
description: 记录 macOS regular 人员排期负荷矩阵从固定 84pt 行高改为 density-aware 紧凑行高，并通过原生 +N overflow Menu 保留全部任务 Quick Edit 入口的 Before/After 证据。
---

# Issue #438 — Compact macOS Schedule Load Matrix

## 结论

用户指出负荷矩阵在“紧凑”密度下仍存在过大行间距与低空间利用率。根因是 `PeopleScheduleView.matrixRowHeight` 固定为 `max(84 * typeScale, hitHeight + 16)`，完全忽略 `model.scheduleDensity`。

修复后：

- macOS pointer 负荷矩阵基础人员行高与 density 联动：compact `48pt`、standard `60pt`、comfortable `84pt`，并随 Dynamic Type 缩放；iPad regular 保持 `56pt / 64pt / 84pt` 触控行高。
- 单元格内部垂直 padding、spacing 与任务摘要行高按 density 收紧：compact 为 `20pt` 任务行、`2pt` spacing、`3pt` 上下 padding，2 条任务摘要与 1 条 overflow 入口精确落在 `48pt` 行内。
- compact / standard 每格最多直接显示 2 条任务摘要，comfortable 最多 3 条；其余任务通过原生 `Menu` `+N` 入口列出并继续复用 Quick Edit。
- 空行不再被固定 `84pt` 撑高；在 demo 的 3 人带任务数据下，人员区总行高由 `3 × 84 = 252pt` 降至 `3 × 48 = 144pt`，同视口可见行容量提升 75%。
- 同时修复矩阵空白格容器与创建按钮共用同一 accessibility identifier 的问题：容器保留 `schedule-matrix-<row>-<day>`，创建按钮改为 `schedule-matrix-add-<row>-<day>`，使矩阵 AX audit 通过。

## Before

- [用户反馈 · 紧凑密度仍使用 84pt 行高，人员行间距过大](before-matrix-round1.png)

## After

- [After · Light compact 矩阵（48pt 行高）](after-matrix-compact-round1.png)
- [After · 完整窗口](after-matrix-light-window.png)
- [After · 任务列（2 条直接摘要 + `+1` overflow 入口）](after-matrix-tasks-overflow-round1.png)
- [After · Dark](after-matrix-dark-round1.png)
- [After · Accessibility 3](after-matrix-accessibility3-round1.png)

## 实现

- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - `matrixRowHeight` 从固定 84pt 改为 `ScheduleTaskMetrics.matrixRowHeight(density:macOSPointer:typeScale:)`。
  - 新增 `matrixRowHeight`、`matrixTaskRowHeight`、`matrixCellSpacing`、`matrixCellVerticalPadding`、`matrixVisibleTaskLimit`、`matrixTaskPartition` 纯函数，供视图与单元测试共用。
  - `PeopleScheduleMatrixCell` 通过 `matrixTaskPartition` 拆分直接显示与 overflow 任务；最后一条直接摘要行内嵌原生 `+N` Menu，选择任一隐藏任务后设置 `draft` 并复用既有 `TaskEditorView` Quick Edit popover。
  - 空白格与已有任务格的创建按钮统一使用 `schedule-matrix-add-<row>-<day>`，外层单元格保留 `schedule-matrix-<row>-<day>`，消除重复 identifier。
- `Tests/KshiftCoreTests/PeopleScheduleTests.swift`
  - 新增矩阵 density metrics 测试：三档密度、macOS pointer / iPad touch、Dynamic Type 缩放、2/3 条任务的行内高度上限、旧 84pt 容量对比、compact / comfortable overflow 分区。
- `Tests/KshiftCoreTests/ToolbarCompositionTests.swift`
  - 新增源码结构回归：矩阵必须调用 density metrics 与 overflow 入口，并禁止恢复固定 `84pt` 行高。
- `docs/specs/ui.md`
  - 新增 `UI-PPL-049`，更新 `QA-UI-012`，记录矩阵 density 行高、直接摘要上限、`+N` Menu 与 AX 验证要求。

## 实际验证

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| PeopleSchedule / Toolbar tests | `swift test --filter 'PeopleScheduleTests\|ToolbarCompositionTests'` | PASS — 23 PeopleScheduleTests + 10 ToolbarCompositionTests = 33，0 failures |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 198 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| macOS AX audit（矩阵初始） | `swift scripts/audit-macos-accessibility.swift` | PASS — 516 elements / 140 interactive / 0 issues |
| macOS AX audit（overflow Menu 打开） | `swift scripts/audit-macos-accessibility.swift` | PASS — 518 elements / 140 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform / UI boundaries | `./scripts/check-platform-boundaries.sh`、`python3 scripts/check_ui_capability_boundaries.py`、`python3 scripts/test_check_ui_capability_boundaries.py` | PASS — 26 UI boundary tests |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 438` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 22` | PASS — expected count match (22) |
| Manual interaction | 真实 macOS Debug App | PASS — 紧凑矩阵 48pt 行高；Mia Dec 15 显示 `Schedule launch window`、`Ship brief` 与 `+1`；打开 `+1` 选择 `Done item` 后 Quick Edit 正确载入 `Done item`；Light / Dark / Accessibility 3 无裁切 |

原始输出：

- [people-schedule-and-toolbar-tests.txt](people-schedule-and-toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ax-audit.json](ax-audit.json)
- [ax-audit-overflow.json](ax-audit-overflow.json)
- [r0.txt](r0.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [ui-boundary-tests.txt](ui-boundary-tests.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 证据边界

- 物理设备 VoiceOver 人工朗读：未运行；已验证 AX tree、identifier 唯一性与原生 Menu 可访问标签。
- 物理设备 Increase Contrast 人工视觉验收：未运行。
- iPad regular 矩阵视觉截图：未运行；已通过 touch metrics 单元测试与 iOS Debug build，macOS regular 完成真实 App Light/Dark/Accessibility 3 验证。
- Windows gpui 人员排期：不适用；该矩阵为 shared SwiftUI macOS/iPad regular surface。

## 回滚

回退 `PeopleScheduleView` 的矩阵行高与单元格布局到固定 84pt / 3 条堆叠实现；不改变排期算法、任务摘要 Quick Edit 能力、任务数据和合同。
