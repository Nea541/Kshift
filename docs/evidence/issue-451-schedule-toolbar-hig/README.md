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
description: 记录 macOS 人员排期顶部区域从三层堆叠收敛为标题栏 + 单一平铺原生工具栏的 Before/After、用户复核迭代、结构测试、真实 App 截图与 AX 审计。
---

# Issue #451 — Apple HIG People Schedule Toolbar

## 结论

Full-height macOS 人员排期顶部已收敛为两层：

1. 窗口标题栏：项目标签、新建项目 Tab、快照状态。
2. 唯一一条 `mac-workspace-toolbar`：使用系统 `.bar` 表面、底部 hairline 和共享 `KshiftToolbarGroup(surface: .plain)` 语义分组，不再把每个控件组包成 Liquid Glass 胶囊。

### 第二轮迭代（用户复核后）

第一轮 PR 实现把 `负荷矩阵 / 月 / 紧凑` 合并成一个 `schedule-display-options` 胶囊菜单；用户复核认为“不够产品化、不符合 Apple HIG”，并提供了被拒绝的胶囊截图：

![Rejected first iteration — combined view options capsule](iteration-1-rejected-display-pill.png)

本次迭代据此调整 Active Spec（`UI-PPL-051`、`QA-UI-022`、`UI-PPL-040`、`UI-GLS-013`、`UI-GLS-008`）：

- 删除第一轮 `schedule-display-options` 合并摘要菜单（当前源码中不存在该控件），不再使用 `负荷矩阵 · 月 · 紧凑` 这类复合标签。
- 工具栏改为平铺原生 macOS 语言：`Navigation → View → Count → Search → Utility → Primary`。
- 日期导航：`< / 今天 / > / DatePicker`，其中 `今天` 为带 `calendar` SF Symbol 的 60×32 可读文本按钮，`DatePicker` 保留原生样式。
- 视图控制拆分为三个直接可达的原生控件：展示方式 segmented（SF Symbol + tooltip + `accessibilityValue`）、周期 segmented、带可见 `密度` 标签的 pop-up；三者各有独立 AX identifier 与 value。
- 变量与状态分层：搜索使用共享 SwiftUI `WorkspaceSearchField` 的 7pt 连续圆角、细边框/focus ring 与清除按钮；统计为 Secondary Label；排序/筛选/更多为 32×32 无边框图标按钮；仅保留一个 `.borderedProminent` `+ 新建`。
- 响应式：内容宽度 `>=860pt` 单行；`620–859pt` 或 Accessibility 大字号回退两行；`<620pt` 使用窄布局并把密度、排序、筛选折叠进 `schedule-overflow`，仍无裁切。
- 真实 App AX 审计：`mac-workspace-toolbar`、导航/视图/搜索/utility/primary 标识全局唯一；`schedule-display-options` 数量为 `0`；`今天` 热区为 `60×32`，utility 图标为 `32×32`；排序/筛选/更多均为中文 label/value。

## Before / After

![People Schedule toolbar before and after — regular](before-after-regular.png)

![People Schedule toolbar top band before and after](before-after-toolbar.png)

![People Schedule toolbar before and after — Dark](before-after-dark.png)

- [Before · user report](before-user-report.png)
- [Before · Light](before-light.png) / [Dark](before-dark.png) / [Accessibility 3](before-accessibility3.png)
- [Iteration 1 · rejected combined pill](iteration-1-rejected-display-pill.png)
- [After · Light](after-light.png) / [Dark](after-dark.png) / [Accessibility 3](after-accessibility3.png)
- [After · 1142pt Light](after-1142-light.png) / [Dark](after-1142-dark.png) / [Accessibility 3](after-1142-accessibility3.png)
- [After · 940pt compact two-row](after-940-light.png)
- [After · 820pt narrow overflow](after-820-narrow.png)
- [AX audit](ax-audit.txt)

Before 图来自 `origin/main` 的三层工具栏状态。`after-light/dark/accessibility3` 是最终 Debug App 在 `1142×845` 窗口、Demo 模式下的真实窗口捕获；`after-1142-*`、`after-940-light`、`after-820-narrow` 来自 `PeopleScheduleToolbarVisualTests` 的 `NSWindow` 渲染，用于锁定精确宽度断点。用户复核被拒的第一轮胶囊截图保留为 `iteration-1-rejected-display-pill.png`。

## 实现范围

- `Sources/KshiftUI/KshiftRootView.swift`
  - `macWorkspaceDetail` 在 `.peopleSchedule` 下跳过第二套全局工具栏。
  - 共享 `WorkspaceSearchField` 使用 7pt 连续圆角、轻填充、细边框、focus ring 与清除按钮，保留 `workspace-search-field`。
  - `WorkspacePrimaryNewTaskButton` 增加 `.nativeProminent` presentation，供 full-height macOS 排期主操作使用；其他调用继续保留原 glass presentation。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 新增 `unifiedMacScheduleToolbar`、regular/compact/narrow 三档布局与平铺原生辅助控件。
  - 删除 `scheduleUnifiedDisplayGroup/Menu`、`scheduleDisplaySummaryTitle` 与 `schedule-display-options` 类复合菜单；新增独立的 `scheduleMacPresentationPicker`、`scheduleMacPeriodPicker`、`scheduleMacDensityPicker`。
  - 新增 `ScheduleMacToolbarIconButton`、`ScheduleMacToolbarTextButton`、`ScheduleMacToolbarMenu`，统一 32pt pointer 热区、hover/pressed/focus 反馈与本地化 AX。
  - 保留既有 compact iOS、iPad/legacy regular 路径与矩阵密度逻辑；共享 `KshiftUI` 不导入 AppKit，不含 `#if os`。
- `Tests/KshiftCoreTests/`
  - `ToolbarCompositionTests`、`WorkspaceSnapshotToolbarTests` 更新为平铺原生 toolbar、独立 view controls、无玻璃胶囊、溢出折叠、AX 标识与唯一 primary 的断言。
  - `PeopleScheduleToolbarVisualTests` 增加 `820pt` narrow 捕获，覆盖 Light、Dark、Accessibility 3、940pt compact 与 820pt narrow。
- `docs/specs/ui.md`
  - 更新 `UI-PPL-051`、`QA-UI-022`、`UI-PPL-040`、`UI-GLS-013` 与 `UI-GLS-008`，明确 full-height macOS PeopleSchedule 使用平铺原生 toolbar，禁止 `schedule-display-options` 合并摘要胶囊。

## 实际测试

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Full Swift tests | `make swift-test` | PASS — 232 XCTest（13 skipped）+ 6 adapter + 7 Swift Testing，0 failures |
| Toolbar/Schedule focused tests | `KSHIFT_FFI_PATH=... KSHIFT_SCHEDULE_TOOLBAR_VISUAL_DIR=/tmp/issue451-final-visual swift test --filter ToolbarCompositionTests --filter WorkspaceSnapshotToolbarTests --filter PeopleScheduleTests --filter PeopleScheduleToolbarVisualTests --filter KshiftPlatformIsolationTests` | PASS — 44 core XCTest + 3 adapter tests，0 failures |
| macOS Debug build | `make mac-build` | PASS — `BUILD SUCCEEDED` |
| iOS arm64 Simulator compile | `xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build` | PASS — `BUILD SUCCEEDED` |
| R0 docs | `./scripts/check-r0.sh` | PASS — R0 checks passed |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS — 8 active specs；611 unique rule IDs/texts |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| Platform capabilities | `python3 scripts/check_platform_capabilities.py` | PASS — 19 classified surfaces / 4 adapter utilities / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs / 15 commands / 50 client methods / 57 FFI symbols / 21 utilities |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS — CLI contract checks passed |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 451` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 10` | PASS — 10 task worktrees；#451 active、clean、pushed、unmerged；0 cleanup candidates |
| Real App AX audit | `ax-audit.txt`（Debug App，1142×845，PeopleSchedule） | PASS — tracked toolbar IDs unique；`schedule-display-options count=0`；Today 60×32；utility 32×32 |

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
- [ax-audit.txt](ax-audit.txt)

## 证据边界

- 真实 App 截图与 AX 审计来自 `build/DerivedData/Build/Products/Debug/Kshift-macOS.app`（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`），窗口为 `1142×845`；`KSHIFT_FORCE_COLOR_SCHEME` 与 `KSHIFT_FORCE_DYNAMIC_TYPE` 固定 Light/Dark/Accessibility 3。
- `schedule-toolbar-1142-light/dark/accessibility3`、`schedule-toolbar-940-light`、`schedule-toolbar-820-narrow` 在 `PeopleScheduleToolbarVisualTests` 中由 `NSWindow` + `CGWindowListCreateImage` 渲染生成；命名与断点一一对应。
- 物理 VoiceOver 人工朗读、真实指针悬停计时与性能基准：**未运行**。AX 树已验证 label/value/identifier、热区和唯一性；真实指针/朗读体验仍需人工复核。
- iOS 运行时：**未运行**；共享 `KshiftUI` 的 iOS arm64 Simulator 编译通过，compact 路径未做 UI 自动化复跑。
- 真实 GitHub 写入、规则编辑或数据服务：不适用；本任务只调整呈现层，无协议、FFI、能力、持久化或业务数据变化。

## 回滚

恢复 `KshiftRootView.swift`、`PeopleScheduleView.swift`、相关测试与 `docs/specs/ui.md` 到 base `4b46fd55` 即可；不涉及任务数据、服务端合同或 FFI。
