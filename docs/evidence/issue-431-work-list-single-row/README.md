---
slug: /evidence/issue-431-work-list-single-row
title: Issue #431 — Single-Row macOS Work List Toolbar
type: evidence
status: review
updated: "2026-12-15"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Work List
  - Toolbar
  - Adaptive Layout
  - Accessibility
description: 记录 regular macOS Work List 从误判 compact 的两行工具栏恢复为 1142pt 单行布局的 Before/After、AX、测试与跨平台回归证据。
---

# Issue #431 — Single-Row macOS Work List Toolbar

## 结论

1142pt regular macOS 窗口中，Full-Height Sidebar 占 226pt，Work List 内容区实际约 915pt。旧逻辑以 `< 1000pt` 判断 compact，导致标准字号仍拆成两行：

- 第一行只有“列表”和“新建”；
- 第二行搜索框几乎占满整行；
- `新建` 与主要高频操作分离；
- 搜索框视觉权重过高。

修复后，标准字号在 1142pt 窗口使用单行布局；只有 `horizontalSizeClass == .compact`、Accessibility Dynamic Type 或内容宽度小于 860pt 时才回退两行。单行搜索框最大宽度为 360pt。

## Before / After

![Work List toolbar before and after](before-after-work-list-toolbar.png)

- [用户标注的 Before](before-user-annotation.png)
- [完整 Before · Light](before-work-list-two-row-light.png)
- [完整 After · Light](after-work-list-single-row-light.png)
- [完整 After · Dark](after-work-list-single-row-dark.png)
- [After · Accessibility 3，回退两行](after-work-list-toolbar-accessibility3.png)

所有 macOS 截图来自最终 Debug build 的 1142pt 宽窗口（2284 × 1690 px @2x）。

## 实现

- 新增 `WorkListToolbarMetrics`：
  - compact content width threshold：`860pt`；
  - regular search min / ideal / max：`160 / 260 / 360pt`。
- `usesCompactToolbar` 现在只在以下情况返回两行：
  - iOS compact；
  - Accessibility Dynamic Type；
  - 内容宽度小于 860pt。
- 单行顺序改为：`List Menu → Search → Scope Menu → Filter+More → New`。
- Search 位于 List 后，右侧使用明确 `Spacer(minLength: 8)`，将 scope、utility、primary 对齐到 trailing。
- 保持单层 Menu 胶囊、语义玻璃分组和全部既有 AX identifier。
- 更新 `UI-WORK-015`、`QA-UI-016` 与 `swiftui.task.search` mapping。

## 实际测试

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Toolbar composition | `swift test --filter ToolbarCompositionTests` | PASS — 7/7 |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 194 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS toolbar / touch | `testCompactScheduleToolbarKeepsSemanticGroupsSeparated`、`testCoreActionsMeetMinimumTouchTargets` | PASS — 2/2 |
| macOS AX audit | `swift scripts/audit-macos-accessibility.swift` | PASS — 277 elements / 24 interactive / 0 issues |
| Toolbar AX geometry | `work-list-toolbar-ax.txt` | PASS — layout/search/scope/filter/new 全部 `y=106` 同一行；search `360pt` 宽 |
| R0 | `./scripts/check-r0.sh` | PASS |
| Catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 62 mappings / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relation audit | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 431` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 19` | PASS — expected count match |

原始输出：

- [toolbar-tests.txt](toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [accessibility-audit.txt](accessibility-audit.txt)
- [accessibility-audit.json](accessibility-audit.json)
- [work-list-toolbar-ax.txt](work-list-toolbar-ax.txt)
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
- 额外任意宽度像素扫描：未运行；结构测试覆盖 860pt 阈值，Accessibility 3 截图覆盖两行回退。
- Windows gpui Work List toolbar parity：不在本 Task 范围。

## 回滚

恢复 `< 1000pt` compact 阈值和 search `140 / 240 / 340pt` frame；不改动数据、过滤、搜索或合同。
