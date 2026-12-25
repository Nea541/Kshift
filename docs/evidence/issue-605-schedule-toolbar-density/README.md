---
slug: /evidence/issue-605-schedule-toolbar-density
title: Issue #605 — 个人空间排期工具栏压缩与空间利用率优化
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
description: 消除个人只读聚合人员排期上方的空搜索行，将搜索与只读刷新收进排期工具区，并使用 ViewThatFits 在单行与紧凑双行间自适应。
---

# Issue #605 — 个人空间排期工具栏压缩与空间利用率优化

## 结论

PASS（真实 `KshiftRootView` SwiftUI 夹具 Light / Dark / Accessibility 3、1142pt 与 940pt 窄窗、真实 Debug App 外部 AX audit、定向/全量 Swift tests、macOS/iOS build 与静态门禁全部通过；等待 PR 合并与用户 UX 终验）。

## Before / After

### Before

个人空间只读聚合的 PeopleSchedule 上方先渲染一整行只剩搜索/overview 的 `macWorkspaceToolbar`，下方排期 toolbar 再占两行，共三层控制带；日期导航与右侧统计之间、行与行之间出现大面积无意义空白。

- [Before — 三层控制带与空搜索行](before/schedule-toolbar-whitespace.png)

### After

真实 `KshiftRootView` 在 1142×845pt、940×760pt 与 Light / Dark / Accessibility 3 下由 `ViewThatFits` 选择紧凑布局：

- [After — 1142pt Light：两行铺满，搜索与只读刷新进入排期工具区](after/personal-schedule-1142-light.png)
- [After — 940pt 窄窗：日期选择器完整保留，首行使用 Navigation + Search + Count + overflow](after/personal-schedule-940-light.png)
- [After — 1142pt Dark](after/personal-schedule-1142-dark.png)
- [After — 1142pt Accessibility 3](after/personal-schedule-1142-accessibility3.png)

1142pt Light 中：

- 第一行：上一周期 / 今天 / 下一周期 / 日期选择器 + 唯一搜索 + `7 项任务 · 1 人` + 只读刷新 overflow。
- 第二行：排期视图 + 周 / 月分段 + 右侧密度 / 排序 / 筛选 / 设置。
- 不再出现单独的「只有搜索框」窗口 toolbar 行；没有重复搜索、重复 filter 或横向隐藏 utility group。

940pt 窄窗中日期文本仍完整显示，搜索与统计仍在首行，第二行保持 Display + Utility，不存在前版日期触发器被压成只剩 chevron 的问题。

### AX audit

真实 Debug App（Demo actor `person-mia`，个人空间 → 人员排期）外部 AX tree：283 elements / 35 interactive，`audit_passed=true`、0 issue、0 duplicate identifier、0 missing identifier。

- [AX JSON](after/ax/macos-light.json)
- [AX 输出](commands/logs/ax-light.txt)

## 实现摘要

- `Sources/KshiftUI/KshiftRootView.swift`
  - 新增 `showsMacWorkspaceToolbar`：在 `.workList` 或个人只读聚合 `.peopleSchedule` 下隐藏窗口级 toolbar；项目可写 PeopleSchedule 保持原系统 toolbar 的搜索、刷新与新建。
  - `WorkspaceSearchField` 提升为同模块可复用组件，供只读聚合排期工具区嵌入唯一搜索。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 新增 `embedsWorkspaceSearch`（仅 `isReadOnlyAggregate && macOS && regular`）。
  - 使用 `ViewThatFits(in: .horizontal)`：宽窗口单行；窄窗口使用 `twoRowEmbeddedSearchScheduleToolbar`，第一行 Navigation + Spacer + Search + Count + overflow，第二行 Display + Spacer + Utility。
  - Accessibility 大字号使用专用 `accessibilityEmbeddedSearchScheduleToolbar`，把搜索、count、display、utility 分成必要行，不出现只剩搜索的空行。
  - Navigation / Display group 使用完整内容尺寸，防止日期选择器被挤压成空白；Count 最小宽度调整为 86pt，避免无谓占用。
  - 只读 refresh 收进 `scheduleOverflowMenu`（`mac-workspace-overflow`），与嵌入搜索均保持唯一 AX identifier。
- `docs/specs/ui.md`
  - 更新 `UI-PPL-040`：说明个人只读聚合嵌入搜索/刷新时的单行与双行契约、Accessibility 回退与唯一 identifier 要求。
- `Tests/KshiftCoreTests/ToolbarCompositionTests.swift`、`WorkspaceSnapshotToolbarTests.swift`、`WorkspaceLauncherVisualTests.swift`
  - 增加只读 toolbar 抑制、嵌入搜索、双行顺序、唯一 identifier 与 940pt 窄窗夹具断言。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 定向源码测试 | `ToolbarCompositionTests` 36/36、`WorkspaceSnapshotToolbarTests` 2/2 | [targeted-tests.txt](commands/logs/targeted-tests.txt) |
| SwiftUI 视觉夹具 | `WorkspaceLauncherVisualTests/testPersonalWorkspaceWorkViewsRenderAggregateDetails` 1/1，含 1142 Light / Dark / Accessibility 3 与 940 Light | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 384（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 真实 App 外部 AX audit | 283 elements / 35 interactive；0 issue、0 duplicate identifier、0 missing | [ax-light.txt](commands/logs/ax-light.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [mac-build.txt](commands/logs/mac-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 749 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | Markdown / JSON / slug 校验通过 | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / reverse coverage passed | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #605`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 本次优化只读聚合的 PeopleSchedule；项目可写 PeopleSchedule 的系统 toolbar 搜索 / 刷新 / 新建路径保持不变。
- Accessibility 大字号允许三行回退以保证所有控件可读，不视为普通密度的默认布局；普通 1142/940pt 使用两行。
- 未运行全量 iOS UI suite；运行了 macOS/iOS Debug build、真实 `KshiftRootView` 夹具与全量 Swift package tests。
- 外部 AX audit 仅运行 Light 场景；Dark / Accessibility 3 由可视化夹具覆盖。
- Worktree 与 branch 暂保留，等待 PR 合并与用户验收。
