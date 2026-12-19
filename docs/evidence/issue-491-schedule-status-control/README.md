---
slug: /evidence/issue-491-schedule-status-control
title: Issue #491 — Refine People Schedule Task Status Control
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - People Schedule
  - Task Status
  - SwiftUI
  - Apple HIG
  - Accessibility
  - macOS
  - iOS
description: 记录将人员排期任务状态控件从双环白盘徽章重构为共享语义 SF Symbol、无环紧凑按钮与原生 Toggle 菜单的 Before/After 证据。
---

# Issue #491 — Refine People Schedule Task Status Control

## 结论

用户指出人员排期任务条上的状态按钮不和谐、不优雅。原实现 `ScheduleTaskStatusBadge` 在每条优先级染色玻璃任务条上叠加：

- 2pt 高饱和状态色环；
- 白色内盘；
- heavy 字重的小符号；
- `circle.dashed` / `clock.fill` / `exclamationmark.octagon.fill` / `checkmark` 独立符号与本地 hex 色板；
- 与可视徽章分离的透明 `Menu` 命中层。

这些层叠形成明显的“靶心”感，并与任务条原有的 priority tint 竞争；blocked 红色同时与 P0 红色语义接近。

本次改为：

- 状态控件直接复用共享 `TaskStatus.symbol` 与 `TaskStatus.tint`：`todo` secondary `circle`、`inProgress` blue `circle.lefthalf.filled`、`blocked` orange `exclamationmark.circle.fill`、`done` green `checkmark.circle.fill`。
- 移除外环和白色内盘；macOS pointer 使用 `18pt` visual frame / `12pt` glyph，touch 使用 `22pt` / `15pt`，任务条左侧保留 `4pt` 内缩，静止态只有一个紧凑 monochrome SF Symbol。
- 状态 glyph 保留在任务条内容层内，避免 Liquid Glass 层把叠层图标弱化；原生 `Menu` 命中层仍覆盖 `32×32pt` macOS / `44×44pt` touch 区域。
- 悬停或键盘焦点仅在 glyph 后增加克制的 neutral 圆形反馈；Increase Contrast 提高反馈明度，Reduce Motion 关闭过渡动画。
- 菜单改用原生 `Toggle` 表达当前状态 checkmark；选择其他状态调用既有 `model.setStatus`，选择当前状态为 no-op。
- 第二轮用户反馈确认前三个圆形状态 glyph 满意、第四个 blocked 八边形不协调；将 blocked 从 `exclamationmark.octagon` 收敛为 `exclamationmark.circle.fill`，四个状态统一为圆形几何，保留 orange 语义。
- `docs/specs/ui.md` 顶部状态语义与 `UI-PPL-006`、`UI-PPL-007`、`UI-PPL-017` 已同步。

## Before / After

- [Before · 真实主分支 Debug App · Light](before-light.png)
- [After · 当前工作树 Debug App · Light](after-light.png)
- [Before / After · 任务条裁剪对照](before-after-tasks.png)
- [After · 任务条局部放大](after-tasks.png)
- [After · 状态菜单与原生 checkmark](after-status-menu.png)
- [After · Dark Mode](after-dark.png)
- [After · Reduce Transparency](after-reduce-transparency.png)
- [After · Accessibility 3](after-accessibility3.png)
- [After · iPhone 18 Pro · Compact 人员排期](after-ios-compact.png)

## 实现

- `Sources/KshiftCore/Models.swift`
  - 第二轮反馈后将 `TaskStatus.blocked.symbol` 从 `exclamationmark.octagon` 调整为 `exclamationmark.circle.fill`，与 `circle` / `circle.lefthalf.filled` / `checkmark.circle.fill` 保持统一圆形几何。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 移除 `ScheduleTaskStatusBadge` 的双环、白盘、heavy 符号和本地状态色板。
  - 新增共享 `ScheduleTaskStatusGlyph`（使用 `TaskStatus.symbol` / `TaskStatus.tint`）与 `ScheduleTaskStatusMenu`（透明原生 Menu 命中层、`Toggle` 菜单项、hover/focus 绑定和 32/44pt 命中区域）。
  - `PeopleScheduleTaskCapsule` 与 `CompactScheduleTaskCapsule` 共用同一可视 glyph 与菜单组件；visible glyph 留在玻璃任务条内容层，避免原生 Menu/Glass 叠层削弱语义色。
  - regular timeline 的标题 leading、day divider、priority badge、Quick Edit、hover preview、拖拽和 resize 逻辑保持原语义；title leading 仅增加 `4pt` glyph 内缩。
- `Tests/KshiftCoreTests/PeopleScheduleTests.swift`
  - 增加 macOS pointer / touch 的 `statusGlyphSize` 与 visual frame 关系断言。
  - 新增 `testTaskStatusSymbolsStayInCircleFamily`，锁定 `todo / inProgress / blocked / done` 的圆形 SF Symbol 映射，防止 blocked 回到八边形。
- `Tests/KshiftCoreTests/ToolbarCompositionTests.swift`
  - 增加源码回归，锁定共享 glyph、透明原生 Menu 命中层、`Toggle` checkmark、`setStatus` no-op guard 与 32/44pt 命中等约束；禁止恢复旧双环、白盘和独立状态 hex。
- `docs/specs/ui.md`
  - 更新顶部任务状态语义说明、`UI-PPL-006`、`UI-PPL-007` 与 `UI-PPL-017`；`updated` 改为 `2026-12-19`。

## 实际验证

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Targeted Swift tests | `KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter 'PeopleScheduleTests\|ToolbarCompositionTests'` | **PASS** — 41 tests, 0 failures（24 PeopleScheduleTests + 17 ToolbarCompositionTests） |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | **PASS** — 260 KshiftCore tests, 13 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `KSHIFT_CARGO_OFFLINE=1 make mac-build` | **PASS** — `BUILD SUCCEEDED` |
| iOS Debug build | `KSHIFT_CARGO_OFFLINE=1 make ios-build` | **PASS** — `BUILD SUCCEEDED` |
| macOS AX audit（默认标识） | `swift scripts/audit-macos-accessibility.swift <pid> ...` | **PASS** — 302 elements / 42 interactive / 0 issues |
| macOS AX audit（含状态按钮标识） | 同上，追加 5 个可见 `schedule-status-*` identifier | **PASS** — 303 elements / 42 interactive / 0 issues；无重复标识 |
| R0 | `./scripts/check-r0.sh` | **PASS** — `R0 checks passed` |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | **PASS** — 78 capabilities / 54 RPCs |
| Platform boundary | `./scripts/check-platform-boundaries.sh` | **PASS** — 19 classified surfaces / 4 adapter utilities / 15 UI exceptions |
| UI boundary | `python3 scripts/check_ui_capability_boundaries.py`、`python3 scripts/test_check_ui_capability_boundaries.py` | **PASS** — 26 tests |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | **PASS** — 78 capabilities / 54 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | **PASS** — `CLI contract checks passed` |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 491` | **PASS** — 1 subject / 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 21` | **PASS** — count match；#491 为 active worktree |
| Diff hygiene | `git diff --check`、changed Markdown local-link check | **PASS** |

原始输出位于本目录：

- [people-schedule-tests.txt](people-schedule-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ax-audit.json](ax-audit.json)
- [ax-audit-status.json](ax-audit-status.json)
- [interaction-after-switch.txt](interaction-after-switch.txt)
- [interaction-noop.txt](interaction-noop.txt)
- [r0.txt](r0.txt)
- [spec-governance.txt](spec-governance.txt)
- [docs-check.txt](docs-check.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 手工交互记录

1. 在真实 Debug App 中打开 `Ship brief` 的状态菜单：四项显示 `待处理 / 进行中 / 受阻 / 已完成`，当前 `待处理` 带原生 checkmark。
2. 选择 `进行中`：`Ship brief` AX 状态更新为 `进行中`，`workspace-snapshot-status` Revision 从 `8` 变为 `9`；任务条 glyph 从 secondary 圆圈切换为 blue 半填充圆。
3. 再次打开菜单并选择当前 `进行中`：Revision 保持 `9`，状态不变，确认当前项为 no-op。
4. 菜单的 SF Symbol 通过 `Label(status.title, systemImage: status.symbol)` 与 AX 子项 ID 保留；当前 macOS 26.3 Debug 运行中视觉上显示系统菜单文字与 checkmark，未绘制菜单项图标。
5. 2026-12-19 blocked glyph 迭代：打开 `VoiceOver` 状态菜单，`受阻` 当前项带原生 checkmark；任务条 glyph 更新为 orange `exclamationmark.circle.fill`，与其余三个圆形状态图标一致；`testTaskStatusSymbolsStayInCircleFamily` 锁定该映射。

## 证据边界

- 系统 **Increase Contrast** 实际开关人工截图：**not run**；`ScheduleTaskStatusGlyph` 已读取 `colorSchemeContrast` 并提升 neutral hover/focus 反馈明度，AX audit 与源码测试通过。
- **1440pt 宽窗口**独立截图：**not run**；已捕获默认 1180pt 宽窗口、Dark、Reduce Transparency、Accessibility 3 和 iPhone compact 视图。状态控件本身不随窗口宽度改变尺寸，标题截断沿用既有 `PeopleScheduleLayout` 约束。
- iOS 物理设备 VoiceOver 与 Increase Contrast 实机听测：**not run**；已完成 iPhone 18 Pro 模拟器视觉检查、iOS Debug build 与 shared SwiftUI 测试。
- 未修改 Rust/FFI、任务数据合同、排期算法、priority palette、Board/Calendar/Table 或 Windows gpui。

## 回滚

回退 `ScheduleTaskStatusBadge` / 旧透明 `Menu` 实现，并恢复 `UI-PPL-017` 原色环白盘规格即可；不涉及数据迁移、协议或持久化回滚。
