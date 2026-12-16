---
slug: /evidence/issue-423-snapshot-toolbar
title: Issue #423 — Snapshot Titlebar Status and Adaptive Schedule Toolbar
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - macOS
  - Snapshot
  - Toolbar
  - People Schedule
  - SwiftUI
description: 记录将当前快照从侧栏提升到窗口状态区，以及修复 People Schedule 右侧工具组裁切的真实 App 证据。
---

# Issue #423 — Snapshot Titlebar Status and Adaptive Schedule Toolbar

## 结论

是的，快照更适合放在箭头指向的顶部项目状态区域，而不是侧栏底部。

快照是项目级 immutable state，与 Project Tabs、刷新和同步状态属于同一语义层；放在 Sidebar 底部会：

- 与导航内容争夺纵向空间。
- 靠近 personal profile row，形成两个互相竞争的 footer。
- 在切换导航后仍占据固定侧栏空间。

本轮已将快照移到右侧 workspace titlebar trailing edge，并修复 People Schedule 工具组在较窄窗口被裁切的问题。

## Before / After

| Before：Sidebar 快照 | Before：右侧工具组裁切 |
| --- | --- |
| [before-sidebar-snapshot.png](before-sidebar-snapshot.png) | [before-clipped-toolbar.png](before-clipped-toolbar.png) |

| After：1142pt 双行工具栏 | After：1000pt + icon-only Snapshot |
| --- | --- |
| [after-snapshot-toolbar-light-1142x845.png](after-snapshot-toolbar-light-1142x845.png) | [after-snapshot-toolbar-narrow-1000x845.png](after-snapshot-toolbar-narrow-1000x845.png) |

其他场景：

- [Wide 单行布局](after-snapshot-toolbar-light-wide.png)
- [Dark Mode](after-snapshot-toolbar-dark-1142x845.png)
- [Accessibility 3 + Reduce Transparency](after-snapshot-toolbar-accessibility3.png)
- [Snapshot Popover](after-snapshot-popover.png)

## 实现

### Snapshot 状态入口

- 从 `MacFullHeightSidebarView` 移除 `TimelineSummaryCard`。
- 新增 `MacSnapshotStatusControl`，位于 workspace titlebar trailing edge。
- 正常宽度显示 `R<revision> <completed>/<total>`。
- titlebar 宽度低于 `860pt` 时自动收为 icon-only。
- Accessibility identifier：`workspace-snapshot-status`。
- Accessibility value：`Revision 8，今日完成 1/3`。
- Popover 包含完整 Revision、今日完成和进度条，并固定向左侧展开，避免越出窗口。

### Adaptive People Schedule Toolbar

- Regular toolbar 改为 `ViewThatFits(in: .horizontal)`。
- 宽窗口：Navigation → Display → Count → Utility 单行。
- 1142pt 及更窄窗口：Navigation + Count 第一行，Display + Utility 第二行。
- 删除原来用于隐藏 overflow 的横向 ScrollView。
- 右侧 sort/filter/settings 在所有测试宽度均完整可见。
- iPad regular 使用同一策略；iPhone compact week strip 不变。

## 实际测试

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| Swift tests | `swift test` | PASS — 190 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| Snapshot/toolbar structure | `swift test --filter WorkspaceSnapshotToolbarTests` | PASS — 2/2 |
| macOS build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS toolbar/touch tests | `testCompactScheduleToolbarKeepsSemanticGroupsSeparated`, `testCoreActionsMeetMinimumTouchTargets` | PASS — 2/2 |
| macOS AX | `scripts/audit-macos-accessibility.swift` | PASS — 310 elements / 46 interactive / 0 issues |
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
- Windows gpui 布局 parity：不在本 Task 范围。
- Before 截图来自用户提供的真实本地 App 截图；After 截图来自本分支最终 Debug build。
