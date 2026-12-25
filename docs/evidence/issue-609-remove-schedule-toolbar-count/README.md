---
slug: /evidence/issue-609-remove-schedule-toolbar-count
title: Issue #609 — 移除人员排期工具栏统计摘要
type: evidence
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - People Schedule
  - Toolbar
  - Apple HIG
  - Density
  - Accessibility
description: 删除 regular PeopleSchedule 工具栏中的任务/人员统计摘要，并重新分配工具栏语义组以保持空间利用率与 overflow 可达性。
---

# Issue #609 — 移除人员排期工具栏统计摘要

## 结论

PASS（真实 `KshiftRootView` SwiftUI 夹具 Light / Dark / Accessibility 3、1142pt / 940pt、真实 Debug App 外部 AX audit、定向/全量 Swift tests、macOS/iOS build 与静态门禁全部通过；等待 PR 合并与用户 UX 终验）。

## Before / After

### Before

常规人员排期 toolbar 在搜索框与 `...` 菜单之间显示 `7 项任务 · 1 人`，calendar-style 时显示周期统计；用户要求删除该统计信息。

- [Before — 工具栏统计摘要（用户截图）](before/schedule-toolbar-count.png)

### After

- [After — 1142pt Light：统计摘要已移除，Navigation + Search + overflow / Display + Utility](after/personal-schedule-1142-light.png)
- [After — 940pt 窄窗：无统计摘要，日期触发器和所有工具组完整可见](after/personal-schedule-940-light.png)
- [After — 1142pt Dark](after/personal-schedule-1142-dark.png)
- [After — 1142pt Accessibility 3](after/personal-schedule-1142-accessibility3.png)

结果：

- Regular toolbar 的 single-row、two-row、embedded-search 与 Accessibility 回退均不再渲染 `scheduleCountLabel`，也不再出现 `N 项任务 · N 人` / `周期 · N 项` 统计摘要。
- 移除统计后重新分配语义组：无统计占位；嵌入搜索模式的第一行保持 Navigation + Search + overflow，第二行保持 Display + Utility；Accessibility 回退把 overflow 放入 Navigation 行，避免出现只剩导航控件的空行。
- `singleRowScheduleToolbar` 在嵌入搜索时也显式包含 `scheduleOverflowMenu`，因此当宽度足够切换为单行时，只读刷新入口不会丢失。
- compact 内容区顶部 `schedule-task-summary` 是内容层周期摘要而非 toolbar 统计，保持不变；人员分组头、看板列头等必要局部计数不受影响。

### AX audit

真实 Debug App（Demo actor `person-mia`，个人空间 → 人员排期）外部 AX tree：282 elements / 35 interactive，`audit_passed=true`、0 issue、0 duplicate identifier、0 missing identifier；AX JSON 与文本中不存在 `7 项任务` / `1 人` 或 `schedule-task-summary`。

- [AX JSON](after/ax/macos-light.json)
- [AX 输出](commands/logs/ax-light.txt)

## 实现摘要

- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 删除 `scheduleCountLabel` 及所有 regular toolbar 引用。
  - `singleRowScheduleToolbar` 保持 Navigation → Display → Search → overflow → Utility，嵌入搜索时保留唯一只读刷新 overflow。
  - `twoRowScheduleToolbar` 第一行 Navigation + Display、第二行 trailing Utility；`twoRowEmbeddedSearchScheduleToolbar` 第一行 Navigation + Search + overflow、第二行 Display + Utility；Accessibility 回退使用三行，无空占位。
- `docs/specs/ui.md`
  - 更新 `UI-PPL-016`：Regular horizontal-size class 不得在排期工具栏或内容区顶部显示任务/人员统计摘要；compact 内容区摘要保留。
  - 更新 `UI-PPL-021`：Regular 排期工具栏不得显示任务/人员总数或周期统计摘要，不得用不可交互统计文案填充剩余空间。
  - 更新 `QA-UI-034`：验收项由“统计 secondary 文本”改为“排期工具栏无统计摘要”。
- `Tests/KshiftCoreTests/ToolbarCompositionTests.swift`、`WorkspaceSnapshotToolbarTests.swift`
  - 断言 `scheduleCountLabel` 不得回归，保留已移除 count 后的 toolbar 语义组、唯一搜索和唯一 overflow 契约。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 定向源码测试 | `ToolbarCompositionTests` 36/36、`WorkspaceSnapshotToolbarTests` 2/2、`WorkspaceSwiftUISourceTests` 13/13 | [targeted-tests.txt](commands/logs/targeted-tests.txt) |
| SwiftUI 视觉夹具 | `WorkspaceLauncherVisualTests/testPersonalWorkspaceWorkViewsRenderAggregateDetails` 1/1，生成 1142 Light / Dark / Accessibility 3 与 940 Light | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 384（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 真实 App 外部 AX audit | 282 elements / 35 interactive；0 issue、0 duplicate identifier、0 missing；无 toolbar 统计文案 | [ax-light.txt](commands/logs/ax-light.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [mac-build.txt](commands/logs/mac-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 801 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | 303 Markdown / 18 JSON / 300 unique slugs | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / reverse coverage passed | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #609`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 本次仅移除 regular PeopleSchedule toolbar 的统计摘要；compact 内容区周期摘要、人员分组计数、看板列计数和日历内容计数保留。
- 外部 AX audit 仅运行 Light 场景；Dark / Accessibility 3 由可视化夹具覆盖。
- 未运行全量 iOS UI suite；运行了 macOS/iOS Debug build、真实 `KshiftRootView` 夹具与全量 Swift package tests。
- Worktree 与 branch 暂保留，等待 PR 合并与用户验收。
