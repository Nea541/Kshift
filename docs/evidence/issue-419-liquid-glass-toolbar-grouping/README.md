---
slug: /evidence/issue-419-liquid-glass-toolbar-grouping
title: Issue #419 — HIG Liquid Glass Toolbar Grouping
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - macOS
  - iOS
  - SwiftUI
  - Liquid Glass
  - HIG
  - Toolbar
description: 记录按 Apple HIG Toolbars / Liquid Glass 语义分组规则统一各导航场景工具栏的真实 App 证据。
---

# Issue #419 — HIG Liquid Glass Toolbar Grouping

## 结论

已把 `People Schedule`、`Work List`、`Board`、`Calendar`、`Table` 的工具栏收敛为同一语义模型：

1. `Navigation / Period`
2. `View / Display`
3. `Utility`
4. `Primary`

同一语义组内的连续控件共用一个原生 `GlassEffectContainer` 和连续胶囊；不同组之间保持明确间距；`新建` 始终是独立的唯一 primary action。iPad regular People Schedule 因宽度不足改为两行语义工具栏，不再依赖横向裁切。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| Shared Workspace | [before-board-light.png](before-board-light.png) | [after-board-light-1180x845.png](after-board-light-1180x845.png) |
| People Schedule | [before-people-schedule-light.png](before-people-schedule-light.png) | [after-people-schedule-light-1180x845.png](after-people-schedule-light-1180x845.png) |
| Work List | [before-work-list-light.png](before-work-list-light.png) | [after-work-list-light-1180x845.png](after-work-list-light-1180x845.png) |

Before 图来自合并前的真实 Debug App 证据：

- `before-board-light.png`：`docs/evidence/macos-full-height-sidebar/after-board-light.png`。
- `before-people-schedule-light.png`：`docs/evidence/macos-full-height-sidebar/after-window-light.png`。
- `before-work-list-light.png`：`docs/evidence/issue-350-worklist-toolbar/after-worklist-light-1180x845.png`。

Before 图保留原来源路径，避免把旧截图误称为本分支重新运行的结果。

## 导航场景

| 场景 | 文件 | 结果 |
| --- | --- | --- |
| macOS Board | [after-board-light-1180x845.png](after-board-light-1180x845.png) | 日期导航、utility、primary 三组分离 |
| macOS Calendar | [after-calendar-light-1180x845.png](after-calendar-light-1180x845.png) | 与 Board 共用同一 workspace toolbar |
| macOS Table | [after-table-light-1180x845.png](after-table-light-1180x845.png) | 与 Board 共用同一 workspace toolbar |
| macOS People Schedule | [after-people-schedule-light-1180x845.png](after-people-schedule-light-1180x845.png) | 导航、显示、utility 三组连续胶囊 |
| macOS Work List | [after-work-list-light-1180x845.png](after-work-list-light-1180x845.png) | 展示形态与唯一 primary 独立；搜索、范围、筛选/更多分组 |
| macOS Dark | [after-work-list-dark-1180x845.png](after-work-list-dark-1180x845.png) | Dark Mode 下组边界和主次层级保持 |
| iPhone People Schedule | [after-ios-people-schedule-light.png](after-ios-people-schedule-light.png) | 导航组与 utility 组左右分离，FAB 独立 |
| iPhone Work List | [after-ios-work-list-light.png](after-ios-work-list-light.png) | 双行工具栏按语义分组 |
| iPhone Board | [after-ios-board-light.png](after-ios-board-light.png) | 导航、视图、utility 三组保持层次 |
| iPhone Dark | [after-ios-people-schedule-dark.png](after-ios-people-schedule-dark.png) | Dark Mode 通过 |
| iPad People Schedule | [after-ipad-people-schedule-light.png](after-ipad-people-schedule-light.png) | 两行语义工具栏，右侧控件不再横向裁切 |

## 实现

- 新增共享 `KshiftToolbarGroup`、`KshiftToolbarGlassRow` 和 `KshiftToolbarGroupRole`。
- Group 内部控件由单个原生 `GlassEffectContainer`/胶囊承载，不再各自形成玻璃块。
- `KshiftCompactGlassButtonStyle` 与 accent style 检测 group context；位于 group 内时不重复创建玻璃 surface。
- 不同 group 使用 10–12pt 间距；系统 toolbar 使用 `ToolbarSpacer(.fixed)`。
- 条件 group 使用 `glassEffectID`；Reduce Motion 时关闭 morph 动画。
- macOS workspace filter/refresh 使用独立 identifier，避免与 People Schedule 的同名控件发生 AX duplicate。
- iPad regular People Schedule 使用两行布局；compact iPhone 保持单行导航组 + utility 组。
- 更新 `docs/specs/ui.md` 的 `UI-GLS-009` 至 `UI-GLS-013` 和 `QA-UI-011`。
- 更新 `capabilities/ui-map.v1.json` 中既有 task create/search surface 描述；没有新增 capability。

## 实际测试

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| Swift tests | `swift test` | PASS — 186 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests, 0 failures；7 Swift Testing tests PASS |
| Toolbar composition | `swift test --filter ToolbarCompositionTests` | PASS — 3/3 |
| macOS build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS grouping/touch tests | `testCompactScheduleToolbarKeepsSemanticGroupsSeparated`, `testCoreActionsMeetMinimumTouchTargets` | PASS — 2/2 |
| iOS Accessibility audit | `testAccessibilityAudit` | PASS — 1/1 |
| iOS Accessibility XXXL | `testAccessibilityTextSizeKeepsCoreActionsAvailable` | PASS |
| macOS People Schedule AX | `scripts/audit-macos-accessibility.swift` | PASS — 322 elements, 49 interactive, 0 issues |
| macOS Board AX | `scripts/audit-macos-accessibility.swift` | PASS — 309 elements, 40 interactive, 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS |
| Catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |

原始输出见：

- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-ui-test.txt](ios-ui-test.txt)
- [ios-accessibility-audit.txt](ios-accessibility-audit.txt)
- [ios-accessibility-text-size.txt](ios-accessibility-text-size.txt)
- [accessibility-audit-people-schedule.json](accessibility-audit-people-schedule.json)
- [accessibility-audit-board.json](accessibility-audit-board.json)
- [interaction-results.json](interaction-results.json)
- [screenshot-metrics.json](screenshot-metrics.json)

## 证据边界

- 物理设备 VoiceOver 人工朗读：未运行。
- 物理设备 Reduce Transparency / Increase Contrast 视觉检查：未运行；代码路径使用原生环境值并提供非透明回退。
- Windows gpui：不在本 Task 范围。
- Before 图复用已有真实 Debug App 证据，并已在表中注明来源；After 图全部来自本分支最终 Debug build。
- `ios-accessibility-text-size.txt` 记录修复后通过结果；测试通过 `schedule-content-scroll` 定位真实内容滚动容器，而不是依赖屏幕中央 swipe。
