---
slug: /evidence/issue-451-schedule-toolbar-hig
title: Issue #451 — Apple HIG People Schedule Toolbar
type: evidence
status: review
updated: "2026-12-17"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - People Schedule
  - Toolbar
  - Apple HIG
description: 记录 macOS 人员排期顶部区域从三层堆叠收敛为标题栏 + 单一统一工具栏的 Before/After、结构测试、真实 App 截图与构建证据。
---

# Issue #451 — Apple HIG People Schedule Toolbar

## 结论

Full-height macOS 人员排期顶部已从三层堆叠（项目标签/快照状态 + 全局搜索工具栏 + 排期工具栏）收敛为两层：

1. 窗口标题栏：项目标签、新建项目 Tab、快照状态。
2. 唯一一条 `mac-workspace-toolbar`：按 `Navigation → View/Display → Search → Utility → Primary` 排列。

主要变化：

- `KshiftRootView` 在 `.peopleSchedule` 下不再渲染独立的 `macWorkspaceToolbar`；搜索、筛选、刷新、新建等能力由人员排期工具栏承载，消除重复 filter/refresh 与大面积空洞。
- 日期导航保持紧凑：`< / 今天 / > / DatePicker`；`今天` 使用可读文本 + `calendar` 语义，不再使用难辨识的纯 `calendar.badge.clock` 图标。
- `负荷矩阵 / 月 / 紧凑` 收敛为一个 `schedule-display-options` 原生菜单，菜单内保留 `schedule-presentation`、`schedule-period`、`schedule-density` 三个可操作子菜单（AX 实测可达）。
- `N 项任务 · N 人` 改为 `.caption` + `.monospacedDigit()` + `.secondary`，降低只读统计的视觉权重。
- 搜索框由重描边胶囊改为无硬边、轻填充的 8pt 圆角矩形；`新建` 主操作明确显示 `+ 新建` 文本，并提供 `help`、label、hint，作用域不再与左上角新建项目 Tab 混淆。
- sort/filter/ellipsis 收敛为单一 utility glass group：排序与筛选直接可达，刷新与排期布局设置进入 `schedule-overflow`；filter 启用时使用填充符号与 accent 前景，并暴露 `已启用 / 未启用` value。
- 响应式布局采用确定性宽度模式：内容宽度 `>= 880pt` 为单行；`600–879pt` 或 Accessibility 大字号为两行；`< 600pt` 为更紧凑的两行回退。1142pt 窗口（可用内容约 915pt）保持标题栏 + 单行工具栏。

## Before / After

![People Schedule toolbar before and after — 1180 window](before-after-regular.png)

![People Schedule toolbar top band before and after](before-after-toolbar.png)

![People Schedule toolbar before and after — Dark](before-after-dark.png)

- [Before · user report](before-user-report.png)
- [Before · Light](before-light.png) / [Dark](before-dark.png) / [Accessibility 3](before-accessibility3.png)
- [After · Light](after-light.png) / [Dark](after-dark.png) / [Accessibility 3](after-accessibility3.png)
- [After · 1142pt Light](after-1142-light.png) / [Dark](after-1142-dark.png) / [Accessibility 3](after-1142-accessibility3.png)
- [After · 940pt narrow fallback](after-940-light.png)

Before/After 主图与 `before-*` / `after-*` 来自最终 Debug App 的真实窗口捕获：默认 1180×800 窗口、`KSHIFT_CAPTURE_PNG`、Demo 模式、同一 `负荷矩阵 · 月 · 紧凑` 状态；Light/Dark/Accessibility 3 分别通过 `KSHIFT_FORCE_COLOR_SCHEME` 与 `KSHIFT_FORCE_DYNAMIC_TYPE` 固定。`after-1142-*` 与 `after-940-light` 来自 `PeopleScheduleToolbarVisualTests` 的 `NSWindow` + `CGWindowListCreateImage` 捕获，用于验证精确宽度断点与玻璃控件在真实 SwiftUI 窗口中的渲染。

## 实现范围

- `Sources/KshiftUI/KshiftRootView.swift`
  - `macWorkspaceDetail` 在 `.peopleSchedule` 下跳过第二套全局工具栏。
  - 外提 `WorkspaceSearchField` 与 `WorkspacePrimaryNewTaskButton` 共享组件；搜索框改为系统风格圆角矩形；主新建支持 `+ 新建` 文本、help、label、hint。
- `Sources/KshiftUI/PlannerView.swift`
  - 将 `integratesMacWorkspaceToolbar: hidesPlannerHeader` 与 `availableWidth: size.width` 传给 `PeopleScheduleView`。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 新增 `PeopleScheduleToolbarLayoutMode` 与 `unifiedToolbarLayout` 确定性宽度模式。
  - 新增 `unifiedMacScheduleToolbar`、`unifiedRegularScheduleToolbar`、`unifiedCompactScheduleToolbar`、`unifiedNarrowScheduleToolbar`、`scheduleUnifiedDisplayGroup/Menu`、`scheduleUnifiedUtilityGroup`、`scheduleMoreMenu`、`schedulePrimaryGroup`。
  - `schedule-toolbar` 在 full-height macOS 走统一路径；compact iOS 与 iPad/legacy regular 路径保留。
  - 统计、搜索、排序/筛选/更多、日期导航与视图菜单的 help/label/value/identifier 收敛；`scheduleCountLabel` 使用 Secondary Label。
- `docs/specs/ui.md`
  - 更新 `QA-UI-013`、`UI-PPL-021`，新增 `UI-PPL-051`、`QA-UI-022`。
- `Tests/KshiftCoreTests/`
  - `ToolbarCompositionTests`：新增统一工具栏分组顺序、共享组件、搜索形状、display menu、overflow、help/value、Secondary Label 与新建文本断言。
  - `WorkspaceSnapshotToolbarTests`：新增唯一 toolbar 归属、`integratesMacWorkspaceToolbar` 接线与确定性宽度模式测试。
  - `PeopleScheduleToolbarVisualTests`：新增 1142/940、Light/Dark、Accessibility 3 窗口渲染 smoke/capture 测试（仅 `KSHIFT_SCHEDULE_TOOLBAR_VISUAL_DIR` 设置时运行）。

## 实际测试

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Full Swift tests | `make swift-test` | PASS — 232 XCTest（13 skipped）+ 6 adapter + 7 Swift Testing；0 failures |
| Toolbar/Schedule focused tests | `KSHIFT_FFI_PATH=... KSHIFT_SCHEDULE_TOOLBAR_VISUAL_DIR=/tmp/issue-451-visual-final swift test --filter 'ToolbarCompositionTests|WorkspaceSnapshotToolbarTests|PeopleScheduleTests|PeopleScheduleToolbarVisualTests'` | PASS — 44/44，0 failures |
| macOS Debug build | `make mac-build` | PASS — `BUILD SUCCEEDED` |
| iOS arm64 Simulator compile | `xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build` | PASS — `BUILD SUCCEEDED` |
| R0 docs | `./scripts/check-r0.sh` | PASS — R0 checks passed |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS — 8 active specs；611 unique rule IDs/texts |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs；catalog sha256 `4ff94cea208889c8fd0a0353d1f8ec51ee5aebd3c7e921d678b8aa6331fd08aa` |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| Platform capabilities | `python3 scripts/check_platform_capabilities.py` | PASS — 19 classified surfaces / 4 adapter utilities / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs / 15 commands / 50 client methods / 57 FFI symbols / 21 utilities |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS — CLI contract checks passed |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 451` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 10` | PASS — 10 task worktrees；#451 active、clean、pushed、unmerged |

原始输出：

- [swift-tests.txt](swift-tests.txt)
- [targeted-tests.txt](targeted-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [r0.txt](r0.txt)
- [spec-governance.txt](spec-governance.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [platform-capabilities.txt](platform-capabilities.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 证据边界

- 真实 App 的 AX 菜单结构已通过 CUA 检查：`schedule-display-options` 展开后可见 `schedule-presentation`、`schedule-period`、`schedule-density` 三个子菜单并显示 `负荷矩阵 / 月 / 紧凑`；`schedule-overflow`、`sort-menu`、`filter-button`、`toolbar-add-task`、`schedule-count-label` 与 `mac-workspace-toolbar` 均在 AX 树中唯一可达。
- 物理 VoiceOver 人工朗读、真实指针悬停/热区测量与性能基准：**未运行**；结构测试覆盖 help/label/value/identifier 与 44pt 组样式，真实 App 截图覆盖视觉状态。
- iOS 运行时：**未运行**；共享 SwiftUI 文件的 iOS arm64 Simulator 编译通过，compact 路径未做 UI 自动化复跑。
- 真实 GitHub 写入、规则编辑或数据服务：不适用；本任务只调整呈现层，无协议、FFI、能力、持久化或业务数据变化。

## 回滚

恢复 `KshiftRootView.swift`、`PeopleScheduleView.swift`、`PlannerView.swift`、对应测试与 `docs/specs/ui.md` 到 base `4b46fd55` 即可；不涉及任务数据、服务端合同或 FFI。
