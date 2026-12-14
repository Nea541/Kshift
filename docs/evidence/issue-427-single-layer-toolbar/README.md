---
slug: /evidence/issue-427-single-layer-toolbar
title: Issue #427 — Single-Layer macOS Toolbar Menus
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Toolbar
  - Menu
  - Liquid Glass
  - Accessibility
description: 记录以单层原生 Menu 胶囊替代 macOS segmented 选择器的真实 App Before/After、AX 与跨平台回归证据。
---

# Issue #427 — Single-Layer macOS Toolbar Menus

## 结论

#425 移除了 `KshiftToolbarGroup` 额外施加的玻璃表面，但 macOS segmented `Picker` 仍会同时绘制外层轨道和内部选中项，所以视觉上仍是“胶囊套胶囊”。

本修复只改 macOS 工具栏选择控件：

- Work List 的展示形态和事项范围改为单层原生 Menu 胶囊。
- People Schedule 的展示、周期和密度改为同一语义玻璃组内的三个 Menu 胶囊。
- Menu 标签收口为一个 `AXMenuButton`，保留 44pt 高度、现有 identifier/value 和原生 `AXPress` / `AXShowMenu` action。
- macOS「今天」按钮改为 icon-only，避免窄工具栏中文字换行。
- iOS 继续使用原生 segmented `Picker` 和 `surface: .plain` group；44pt 触控目标不变。

## Before / After

| Before：segmented 轨道 + 选中项双层胶囊 | After：单层 Menu 胶囊 |
| --- | --- |
| [Work List Before](before-work-list-segmented-track-light.png) | [Work List After · Light](after-work-list-menu-capsules-light.png) |
| [People Schedule Before](before-people-schedule-segmented-track-light.png) | [People Schedule After · Light](after-people-schedule-menu-capsules-light.png) |

其他验证：

- [Work List · Dark](after-work-list-menu-capsules-dark.png)
- [Work List · Accessibility 3 + Reduce Transparency](after-work-list-menu-capsules-accessibility3.png)
- [iPhone · 原生 segmented controls 保持不变](after-ios-native-segmented-controls.png)

所有 macOS 截图来自最终 Debug build 的 1142pt 宽窗口（2284 × 1690 px @2x）。

## 实现

- `WorkListView`
  - macOS：layout / source scope 使用 `Menu`，每个语义组只由 `KshiftToolbarGroup` 提供一层玻璃 surface。
  - iOS：保留 segmented `Picker` 并放入 `surface: .plain` group。
- `PeopleScheduleView`
  - macOS：presentation / period / density 使用三个 Menu 胶囊，共用一个 Display group。
  - iOS：保留原 segmented presentation / period，以及 menu density。
  - macOS「今天」只显示 icon，并保留 accessibility label。
- Menu 标签使用 `accessibilityElement(children: .ignore)` 合并文字、图标和 chevron，避免 SwiftUI 为 label 和 indicator 生成两个重复 AX element。
- 更新 `UI-WORK-015`、`UI-GLS-014`、`UI-PPL-040`、`QA-UI-014` 和 `swiftui.task.search` mapping 描述。

## 实际测试

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Toolbar composition tests | `swift test --filter ToolbarCompositionTests` | PASS — 5/5 |
| Full Swift tests | `make swift-test` | PASS — 192 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS toolbar / touch XCUITest | `testCompactScheduleToolbarKeepsSemanticGroupsSeparated`, `testCoreActionsMeetMinimumTouchTargets` | PASS — 2/2 |
| macOS AX · Work List | `swift scripts/audit-macos-accessibility.swift` | PASS — 277 elements / 24 interactive / 0 issues |
| macOS AX · People Schedule | `swift scripts/audit-macos-accessibility.swift` | PASS — 304 elements / 44 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 62 mappings / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relation audit | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 427` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 17` | PASS — 17 expected task worktrees |

原始输出：

- [toolbar-tests.txt](toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [accessibility-work-list.txt](accessibility-work-list.txt)
- [accessibility-work-list.json](accessibility-work-list.json)
- [accessibility-people-schedule.txt](accessibility-people-schedule.txt)
- [accessibility-people-schedule.json](accessibility-people-schedule.json)
- [interaction-results.json](interaction-results.json)
- [screenshot-metrics.json](screenshot-metrics.json)
- [r0.txt](r0.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 证据边界

- 物理设备 VoiceOver 人工朗读：未运行。
- 物理设备 Increase Contrast 人工视觉验收：未运行。
- Menu 展开后的逐项鼠标点击录屏：未单独采集；AX audit 已验证每个 Menu 暴露 `AXPress` / `AXShowMenu`，结构测试覆盖全部选项和 checkmark 条件。
- Windows gpui toolbar parity：不在本 Bug 范围。

## 回滚

恢复 macOS segmented `Picker`、Work List/Schedule 的 `.plain` group、桌面「今天」文字标签和上一版 AX 标识处理；不改动数据或合同。
