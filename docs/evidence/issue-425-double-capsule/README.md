---
slug: /evidence/issue-425-double-capsule
title: Issue #425 — Single-Surface Toolbar Segmented Controls
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Toolbar
  - Segmented Control
  - Liquid Glass
description: 记录移除 segmented control 外层重复玻璃胶囊的真实 App Before/After、交互和 AX 证据。
---

# Issue #425 — Single-Surface Toolbar Segmented Controls

## 结论

红框中的问题是双层胶囊：系统 segmented control 本身已经有原生表面，外层 `KshiftToolbarGroup` 又绘制了一层 Liquid Glass。

修复后，系统 segmented control 只保留自身的一层原生胶囊；共享玻璃 surface 只用于没有原生底面的裸按钮组。

## Before / After

| Before：双层胶囊 | After：Work List 单层系统胶囊 |
| --- | --- |
| [before-work-list-double-capsule.png](before-work-list-double-capsule.png) | [after-work-list-single-surface-light.png](after-work-list-single-surface-light.png) |

其他验证：

- [Work List Dark](after-work-list-single-surface-dark.png)
- [Work List Accessibility 3 + Reduce Transparency](after-work-list-single-surface-accessibility3.png)
- [People Schedule display controls](after-people-schedule-single-surface-light.png)
- [iPhone view picker](after-ios-view-picker-single-surface.png)

## 实现

- `KshiftToolbarGroup` 新增 `surface: .glass / .plain`。
- `.glass`：保留共享 Liquid Glass cluster，用于裸按钮。
- `.plain`：只负责顺序、间距和无障碍分组，不创建第二个视觉容器。
- Work List：
  - layout segmented picker 使用 `.plain`。
  - source-scope segmented picker 使用 `.plain`。
  - filter/more 与 primary create 仍保留 glass surface。
- People Schedule：
  - presentation、period segmented controls 使用 `.plain`。
  - utility buttons 仍保留 glass surface。
- Compact Planner 的 view mode picker 使用 `.plain`。
- 更新 `UI-GLS-014`、`QA-UI-014` 和既有 UI mapping surface 描述。

## 实际测试

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| Toolbar surface tests | `swift test --filter ToolbarCompositionTests` | PASS — 4/4 |
| Full Swift tests | `swift test` | PASS — 191 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS toolbar/touch tests | `testCompactScheduleToolbarKeepsSemanticGroupsSeparated`, `testCoreActionsMeetMinimumTouchTargets` | PASS — 2/2 |
| macOS AX | `scripts/audit-macos-accessibility.swift` | PASS — 282 elements / 28 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS |
| Catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |

原始输出：

- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [accessibility-audit.txt](accessibility-audit.txt)
- [accessibility-audit.json](accessibility-audit.json)
- [interaction-results.json](interaction-results.json)
- [screenshot-metrics.json](screenshot-metrics.json)

## 证据边界

- 物理设备 VoiceOver 人工朗读：未运行。
- 物理设备 Increase Contrast 人工视觉验收：未运行。
- Windows gpui toolbar parity：不在本 Bug 范围。
- Before 截图来自用户提供的真实本地 App 截图；After 截图来自本分支最终 Debug build。
