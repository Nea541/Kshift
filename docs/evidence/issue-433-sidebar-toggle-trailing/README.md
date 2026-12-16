---
slug: /evidence/issue-433-sidebar-toggle-trailing
title: Issue #433 — Trailing macOS Sidebar Toggle
type: evidence
status: review
updated: "2026-12-15"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Full-Height Sidebar
  - Sidebar Toggle
  - Window Chrome
description: 记录 macOS Full-Height Sidebar 折叠按钮从 traffic lights 旁移动到侧边栏右侧 8pt inset 的 Before/After、AX 与折叠态回归证据。
---

# Issue #433 — Trailing macOS Sidebar Toggle

## 结论

展开态 Full-Height Sidebar 的折叠按钮原先位于 traffic lights 右侧，和项目行/侧边栏内容没有清晰的右边界关系。修复后：

- traffic lights 保持左上；
- toggle 位于侧边栏标题行 trailing edge；
- toggle 右侧与内容区统一使用 8pt inset；
- toggle 仍为 44pt hit target，并与 traffic lights 同一水平基线；
- Sidebar 折叠后，恢复按钮仍出现在 workspace titlebar 左侧。

## Before / After

![Sidebar toggle before and after](before-after-sidebar-toggle.png)

- [用户标注的 Before](before-user-annotation.png)
- [完整 Before](before-toggle-left-light.png)
- [完整 After · Light](after-toggle-right-light.png)
- [完整 After · Dark](after-toggle-right-dark.png)
- [完整 After · Accessibility 3](after-toggle-right-accessibility3.png)
- [折叠态恢复按钮仍在工作区左侧](after-toggle-right-collapsed.png)

所有 macOS 截图来自最终 Debug build 的 1142pt 宽窗口。

## 实现

- `MacWorkspaceShell.sidebar` 标题行顺序改为 `traffic-light clearance → Spacer → toggle`。
- toggle 增加 `8pt` trailing padding，与 Sidebar 项目行和内容区右边界对齐。
- icon、44pt hit target、help、`⌘⌃S`、AX label/value、`mac-sidebar-toggle` identifier 均保持不变。
- 折叠态 `workspaceTitlebar` 的控制顺序未变。
- 更新 `UI-WS-009` 与 `QA-UI-017`。

## 实际测试

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Sidebar toggle composition | `swift test --filter ToolbarCompositionTests` | PASS — 8/8 |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 195 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS touch targets | `testCoreActionsMeetMinimumTouchTargets` | PASS — 1/1 |
| macOS AX audit | `swift scripts/audit-macos-accessibility.swift` | PASS — 277 elements / 24 interactive / 0 issues |
| Toggle AX geometry | `sidebar-toggle-ax.txt` | PASS — `mac-sidebar-toggle` 为 `44 × 44pt`，`AXPress` 可用 |
| Collapsed-state interaction | AX `AXPress` + window capture | PASS — 折叠后 toggle 位于 workspace titlebar 左侧 |
| R0 | `./scripts/check-r0.sh` | PASS |
| Catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 62 mappings / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relation audit | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 433` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 20` | PASS — expected count match |

原始输出：

- [toolbar-tests.txt](toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [accessibility-audit.txt](accessibility-audit.txt)
- [accessibility-audit.json](accessibility-audit.json)
- [sidebar-toggle-ax.txt](sidebar-toggle-ax.txt)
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
- 折叠动画逐帧录屏：未单独采集；最终展开/折叠状态截图和 AX press 已验证。
- iOS/iPad regular 与 Windows gpui：不适用；本 Task 只改 macOS Full-Height Sidebar。

## 回滚

恢复展开态标题行顺序为 `clearance → toggle → Spacer` 并移除 trailing padding；不改动 Sidebar 内容、数据或合同。
