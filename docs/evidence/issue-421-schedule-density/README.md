---
slug: /evidence/issue-421-schedule-density
title: Issue #421 — macOS People Schedule Density
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - People Schedule
  - macOS
  - SwiftUI
  - Density
  - Gantt
description: 记录 macOS regular People Schedule 在保持日对齐任务条与交互语义的前提下收紧纵向密度的真实 App 证据。
---

# Issue #421 — macOS People Schedule Density

## 结论

macOS regular 时间轴现在使用独立的 pointer-density metrics，不再复用 iPad/iPhone 的 touch metrics：

| Metric | Before | After macOS compact | Touch baseline |
| --- | ---: | ---: | ---: |
| 单 lane 人员行最小高度 | 56pt | **36pt** | 56pt |
| Compact lane pitch | 40pt | **32pt** | 40pt |
| Task bar visual height | 36pt | **26pt** | 36pt |
| External hit target | 44pt | **32pt** | 44pt |
| Status badge | 22pt | **18pt** | 22pt |
| Date horizontal inset | 8pt | **6pt** | 8pt |
| Corner radius | 10pt | **8pt** | 10pt |

默认紧凑密度下：

- 单 lane 行容量提升约 **50%**（560pt 高度：10 → 15 行）。
- Lane 容量提升 **25%**（640pt 高度：16 → 20 lane）。
- 任务条视觉高度降低 **27.8%**，单 lane 行高降低 **35.7%**。

所有任务条仍保持日对齐圆角矩形、状态徽章、时长/priority 语义、hover resize、拖拽、状态菜单和 Quick Edit。

## Before / After

| Before：56pt row / 36pt bar | After：36pt row / 26pt bar |
| --- | --- |
| [before-people-schedule-compact-light.png](before-people-schedule-compact-light.png) | [after-people-schedule-compact-light.png](after-people-schedule-compact-light.png) |

Before 截图来自合并前 `issue/419-liquid-glass-toolbar-grouping` Debug build；After 截图来自本分支最终 Debug build。两者均使用 `1142×845pt` 窗口、同一 Demo 数据和紧凑密度。

其他证据：

- [Dark Mode](after-people-schedule-compact-dark.png)
- [Accessibility 3 + Reduce Transparency](after-people-schedule-compact-accessibility3-reduce-transparency.png)
- [iPhone touch baseline](after-ios-people-schedule-touch.png)

## 实现

- `ScheduleTaskMetrics` 拆分为 touch 和 macOS pointer density。
- macOS compact metrics：`26pt` visual / `32pt` hit / `32pt` lane pitch / `36pt` single-lane row。
- Standard / comfortable 也同步按比例收敛为 `30/36/38/42` 与 `34/40/44/48`。
- Task view 外部使用 32pt hit frame，内部 glass bar 垂直居中保持 26pt 视觉高度，不跨入相邻 lane。
- 标题 clipping 与 trailing reservation 改为按所有可见 label、间距和 padding 求和，避免 Accessibility 字号下标题与 priority badge 重叠。
- Accessibility 字号下隐藏 in-bar priority badge；priority 仍保留在完整 accessibility label。
- iPad/iPhone 继续使用 `36pt` visual / `44pt` touch target 和原有 lane pitch。
- 更新 `UI-PPL-006`、`UI-PPL-042`、`QA-UI-012` 与既有 UI mapping surface 描述。

## 实际测试

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| People Schedule tests | `swift test --filter PeopleScheduleTests` | PASS — 22/22 |
| Full Swift tests | `swift test` | PASS — 188 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS touch targets | `testCoreActionsMeetMinimumTouchTargets` | PASS — 1/1 |
| macOS AX | `scripts/audit-macos-accessibility.swift` | PASS — 311 elements / 45 interactive / 0 issues |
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
- [ios-touch-targets.txt](ios-touch-targets.txt)
- [accessibility-audit.txt](accessibility-audit.txt)
- [accessibility-audit.json](accessibility-audit.json)
- [screenshot-metrics.json](screenshot-metrics.json)
- [interaction-results.json](interaction-results.json)

## 交互检查

- `Schedule launch window` 任务条可点击并打开 `task-editor-popover`。
- Task bar pointer target 32pt，不跨入相邻 lane。
- Quick Edit、状态菜单、拖拽和 resize 的 geometry 保持。
- Accessibility 字号下 priority badge 隐藏但 priority 继续由 VoiceOver label 读出。
- `Accessibility 3 + Reduce Transparency` 截图中标题与 trailing label 无重叠。

## 证据边界

- Physical-device VoiceOver 人工朗读：未运行。
- Physical-device Increase Contrast 人工视觉验收：未运行。
- Windows gpui 密度：不在本 Task 范围。
- 截图中的时间轴内容来自 Demo fixture；布局、字体、材质、交互和 AX tree 来自真实 Debug App。
