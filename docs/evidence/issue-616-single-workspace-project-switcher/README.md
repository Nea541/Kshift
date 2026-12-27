---
slug: /evidence/issue-616-single-workspace-project-switcher
title: Issue #616 — 左侧 Workspace Switcher 收敛为唯一项目入口
type: evidence
status: review
updated: "2026-12-27"
owner: "@wyz541"
keywords:
  - Workspace Switcher
  - Project Switcher
  - Notion
  - Apple HIG
  - macOS
  - Navigation
description: 移除 macOS Full-Height Shell 与 regular Sidebar 中重复的 ProjectSwitcher，使左侧 Workspace Switcher 成为唯一项目/工作区容器入口，项目切换由 ProjectTabBar 与项目启动器承载。
---

# Issue #616 — 左侧 Workspace Switcher 收敛为唯一项目入口

## 结论

PASS（真实 `KshiftRootView` SwiftUI 夹具、真实 Debug App 截图与 AX audit、定向/全量 Swift tests、macOS/iOS Debug build 与静态门禁全部通过；等待 PR 合并与用户 UX 终验）。

## 设计决策

按 Notion 式产品语义，**左侧 Workspace Switcher 就是项目/工作区容器切换入口**，不再在顶层并列第二个 ProjectSwitcher：

- macOS Full-Height Shell 左侧保留 `workspace-switcher`（`个人空间` / 团队 Workspace），titlebar 只保留 `ProjectTabBar`、项目 Tab、`new-project-tab` 与项目启动器入口。
- Regular Sidebar（iPad/macOS fallback）同样只保留 Workspace Switcher，不再在下方堆叠 `ProjectSwitcherButton`。
- 项目打开、切换、新建与 GitHub 导入由 `ProjectTabBar` 的 `+` / `new-project-tab` 与 `ProjectLauncherView` 承担，保留全部项目启动器能力。
- compact iPhone 没有左侧 Workspace 侧栏，继续在项目标题保留既有 ProjectSwitcher，避免移动端项目入口丢失。

## Before / After

### Before

左侧 Workspace Switcher「个人空间」与右侧 titlebar 的「项目 ⌄」同时出现在顶部，形成两个语义相近的下拉定位器；用户反馈 red box 标出重复位置。

- [Before — 用户反馈的重复 switcher](before/duplicate-switcher-user.png)
- [Before — 官方 v0.5.1 人员排期截图](before/official-v0.5.1-people-schedule.png)

### After

- [After — 个人空间主页 1142 Light：titlebar 仅保留 Tab + `+`，左侧 Workspace Switcher 唯一](after/personal-home-1142-light.png)
- [After — 个人空间主页 1142 Dark](after/personal-home-1142-dark.png)
- [After — 个人空间主页 1142 Accessibility 3](after/personal-home-1142-accessibility3.png)
- [After — 人员排期 1142 Light](after/people-schedule-1142-light.png)
- [After — 人员排期 940 窄窗](after/people-schedule-940-light.png)
- [After — 人员排期 1142 Dark](after/people-schedule-1142-dark.png)
- [After — 人员排期 1142 Accessibility 3](after/people-schedule-1142-accessibility3.png)
- [After — 真实 Debug App 人员排期截图](after/real-app-people-schedule.png)

真实 AX audit：280 elements / 33 interactive，`audit_passed=true`，0 issue、0 duplicate identifier、0 missing identifier；不存在 `project-switcher`，且 `workspace-switcher`、`new-project-tab`、`mac-workspace-titlebar`、`people-schedule-view` 等入口均可达。

- [AX JSON](after/ax/macos-light.json)
- [AX 输出](commands/logs/ax-light.txt)

## 实现摘要

- `Sources/KshiftUI/Workspace/MacWorkspaceShell.swift`
  - 从 `MacWorkspaceShell` 与 `MacWorkspaceLauncherShell` 的 titlebar 移除 `MacWorkspaceProjectSwitcher` 与对应分隔线；titlebar 现在以 `ProjectTabBar` 开始。
  - 删除 `MacWorkspaceProjectSwitcher` 定义。
  - launcher sidebar 空状态文案从“顶部项目切换器”改为“项目启动器”。
- `Sources/KshiftUI/SidebarView.swift` / `Sources/KshiftUI/KshiftRootView.swift`
  - Regular Sidebar 删除 `ProjectSwitcherButton` 与不再使用的 `project` 参数，仅保留 `WorkspaceSwitcherButton`；`KshiftRootView` 调用同步收敛。
- `scripts/run-macos-release-gates.sh`
  - macOS AX 期望从 `project-switcher` 更新为 `new-project-tab`，继续验证项目入口可达。
- `docs/specs/ui.md`
  - 统一 `UI-WS-004`、`UI-WS-009`、`UI-WS-010`、`UI-WS-012`、`UI-WS-021`、`UI-WS-022` 与 `QA-UI-015`、`QA-UI-024`、`QA-UI-035`：左侧 Workspace Switcher 是唯一顶层项目/工作区入口，macOS titlebar/regular Sidebar 不渲染 ProjectSwitcher；compact iPhone 保留项目标题 ProjectSwitcher。
- `Tests/KshiftCoreTests/ToolbarCompositionTests.swift`、`WorkspaceSwiftUISourceTests.swift`
  - 增加负向源契约断言：`MacWorkspaceShell` 与 `SidebarView` 不得重新引入 `ProjectSwitcherButton` / `MacWorkspaceProjectSwitcher`；验证 `ProjectTabBar`、`new-project-tab` 与 compact iPhone ProjectSwitcher 保留。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 定向源码测试 | `ToolbarCompositionTests` 36/36、`WorkspaceSwiftUISourceTests` 13/13 | [toolbar-tests.txt](commands/logs/toolbar-tests.txt) / [workspace-source-tests.txt](commands/logs/workspace-source-tests.txt) |
| SwiftUI 视觉夹具 | `WorkspaceLauncherVisualTests` 2/2，生成 Personal Home 与 People Schedule 的 1142 Light / Dark / Accessibility 3、940 Light | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 385（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 真实 App AX audit | 280 elements / 33 interactive；0 issue、0 duplicate、0 missing；无 `project-switcher`，`new-project-tab` / `workspace-switcher` 可达 | [ax-light.txt](commands/logs/ax-light.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 801 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | 306 Markdown / 18 JSON / 303 unique slugs | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / reverse coverage passed | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #616`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 不改变 Workspace / Project 数据模型、ProjectTab、ProjectLauncher、GitHub 导入或权限合同；只收敛存在左侧 Workspace 侧栏的 macOS/regular 布局中的第二级 ProjectSwitcher。
- compact iPhone 保留既有 ProjectSwitcher；该布局没有左侧 Workspace 侧栏。
- 未运行全量 iOS UI suite；已运行 macOS/iOS Debug build、真实 `KshiftRootView` 夹具与全量 Swift package tests。iOS compact `ProjectSwitcher` 源契约与 `PlannerView` 路径由源测试覆盖。
- Worktree 与 branch 暂保留，等待 PR 合并与用户验收。
