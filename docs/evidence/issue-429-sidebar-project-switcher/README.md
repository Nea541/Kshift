---
slug: /evidence/issue-429-sidebar-project-switcher
title: Issue #429 — Compact macOS Sidebar Project Switcher
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Full-Height Sidebar
  - Project Switcher
  - Accessibility
description: 记录 macOS 全高侧边栏项目切换器从约 60pt 双行标题收敛为 44pt 单行原生入口的 Before/After、AX 与跨平台回归证据。
---

# Issue #429 — Compact macOS Sidebar Project Switcher

## 结论

原项目切换器由 44pt 按钮和额外 `8pt` 上下 padding 组成，实际约 60pt；同时常驻显示 `FOCUS · 本地项目` 副标题，项目名也没有与下方导航标签共用水平基线。

修复后，macOS Full-Height Sidebar 使用独立 `.macSidebar` 样式：

- 整行 44pt，仅显示项目色点、项目名和切换 chevron。
- 色点占用与导航图标相同的 20pt column。
- 项目名与下方导航标签共用 10pt spacing 和左侧基线。
- code、Repository、binding/freshness 与授权状态通过原生 help、AX value 和项目切换 Popover 保留。
- iOS/iPad regular 原 `.sidebar` 和 `.title` 样式不变，44pt 触控目标保持。

## Before / After

![Project switcher before and after](before-after-project-row.png)

- [用户标注的 Before](before-user-annotation.png)
- [完整 Before](before-work-list-project-row-light.png)
- [完整 After · Light](after-work-list-project-row-light.png)
- [完整 After · Dark](after-work-list-project-row-dark.png)
- [完整 After · Accessibility 3 + Reduce Transparency](after-work-list-project-row-accessibility3.png)
- [iPhone · 原项目切换样式保持不变](after-ios-project-switcher-unchanged.png)

所有 macOS 截图来自最终 Debug build 的 1142pt 宽窗口（2284 × 1690 px @2x）。

## 实现

- `ProjectSwitcherStyle` 新增 `.macSidebar`；只由 `MacFullHeightSidebarView` 使用。
- `MacFullHeightSidebarView` 移除项目行外层上下 padding，只保留 8pt 水平 padding。
- `.macSidebar` 使用 44pt 单行 label，项目名和导航标签都从相同 48pt x-position 起排。
- 项目 name、color dot、chevron 保持原有切换入口；`project-switcher` identifier 不变。
- `accessibilityValue` 继续提供 `FOCUS · 本地项目` 或 Repository/freshness 状态；macOS help 由仅在 `.macSidebar` 生效的 optional modifier 提供。
- 更新 `UI-WS-004`、`UI-WS-010`、`QA-UI-015` 和 `swiftui.project.list` mapping。

## 实际测试

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| macOS project switcher AX | `project-switcher-ax.txt` | PASS — `AXButton`，`210 × 44pt`，value 为 `FOCUS · 本地项目` |
| macOS AX audit | `swift scripts/audit-macos-accessibility.swift` | PASS — 277 elements / 24 interactive / 0 issues |
| Toolbar / sidebar composition | `swift test --filter ToolbarCompositionTests` | PASS — 6/6 |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 193 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS 44pt touch target | `testCoreActionsMeetMinimumTouchTargets` | PASS — 1/1 |
| R0 | `./scripts/check-r0.sh` | PASS |
| Catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 62 mappings / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relation audit | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 429` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 18` | PASS — expected count match |

原始输出：

- [toolbar-tests.txt](toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [accessibility-audit.txt](accessibility-audit.txt)
- [accessibility-audit.json](accessibility-audit.json)
- [project-switcher-ax.txt](project-switcher-ax.txt)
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
- iPad regular 截图：未运行；结构测试确认 `.sidebar` 仍保留副标题，`.macSidebar` 仅由 macOS 使用。
- `testCompactProjectAuditShowsEmptyStateForOtherProject`：在基线 `f6faa6f9` 和本分支均失败，失败点同样是切换后未找到 `Customer Follow-up`。原始基线失败记录见 [ios-project-audit-baseline-failure.txt](ios-project-audit-baseline-failure.txt)；本 Task 未修改该项目审计流程。
- Windows gpui sidebar parity：不在本 Task 范围。

## 回滚

恢复 `MacFullHeightSidebarView` 的 `.sidebar` 默认样式、`10pt / 8pt` padding、双行副标题，以及无 `.macSidebar` 分支的 ProjectSwitcher。不改动数据或合同。
