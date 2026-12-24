---
slug: /evidence/issue-591-project-switcher-sidebar
title: Issue #591 — 项目入口收敛到项目切换列表并精简 Workspace 描述
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Workspace Switcher
  - Project Switcher
  - Sidebar
  - macOS
  - Apple HIG
  - Accessibility
description: 记录从左侧导航移除项目分组、将项目切换/创建/导入集中到 macOS titlebar ProjectSwitcher 列表，并移除 Workspace 可见角色描述的 Before/After、AX 与测试证据。
---

# Issue #591 — 项目入口收敛到项目切换列表并精简 Workspace 描述

## 结论

PASS（实现、结构契约、真实 macOS Light / Dark 走查、外部 AX audit、全量 Swift tests、macOS / iOS Debug build、定向 iOS UI 回归与 R0 门禁均通过；等待 PR 合并与 UX 终态验收）。

调整后的信息架构：

- Workspace Switcher 可见内容只保留色点、Workspace 名称与 chevron；菜单项只保留名称与当前 checkmark，不再显示「个人 · 所有者」「团队 · 成员」等角色描述；AX label/value 仍保留完整类型与角色语义。
- 个人空间 Full-Height Sidebar 只保留「工作视图」与「个人设置」；项目分组、项目行、项目空态与「打开项目启动器…」均已移除。
- 团队 launcher 状态 Sidebar 只显示 Workspace Switcher 与非项目状态提示，不再承载项目搜索、项目列表、新建或 GitHub 导入入口。
- macOS launcher 与 ready 状态的 titlebar 都提供唯一 `project-switcher`（可见文字「项目」），打开后复用「切换项目」Popover：列出当前 Workspace 项目，支持搜索、打开/切换、在新 Tab 打开、创建项目与 GitHub 导入。
- `ProjectTabBar` 与项目多开能力保持不变；launcher 主内容区继续显示当前选中项目的聚焦 Overview。

## 根因与修正

1. **项目层级与导航混用**：个人 Sidebar 与团队 launcher Sidebar 曾直接承载项目浏览列表，使 Project 像页面导航而不是 Workspace 内的协作空间入口，并与 titlebar 项目 Tab 形成重复。
2. **Workspace 名称被次级描述稀释**：`WorkspaceSwitcherButton` 与 launcher header 把 `kind · role` 直接拼到名称旁；现在可见文本只显示名称，类型/角色保留在菜单 AX label/value 与「管理工作区」页面。
3. **项目切换入口统一**：新增 `ProjectSwitcherStyle.titlebar`，在 `MacWorkspaceShell` 与 `MacWorkspaceLauncherShell` 的 titlebar 放置唯一 `project-switcher`；Popover 复用 `ProjectLauncherView(context: .switcher)` 的紧凑单列项目启动器。
4. **AX identifier 去重**：Popover 根容器使用 `project-switcher-list`，上下文为 `project-switcher-workspace-context`；与主内容 `project-launcher` / `project-launcher-workspace-context` 分离，Popover 打开时不再产生重复 identifier。
5. **Active Spec**：更新 `UI-WS-009`、`UI-WS-012`、`UI-WS-021`、`UI-WS-022`、`QA-UI-015`、`QA-UI-024`、`QA-UI-035`。

## Before / After

| 场景 | Before（`a288d4f8`） | After（本 Issue） |
| --- | --- | --- |
| 个人空间 Sidebar | ![个人空间 Sidebar 显示项目分组](before/macos-personal-sidebar-projects-light.png) | ![个人空间 Sidebar 仅保留工作视图与个人设置](after/macos-personal-home-light.png) |
| Workspace Switcher 菜单 | ![菜单项显示个人/团队与所有者/成员描述](before/macos-workspace-menu-roles-light.png) | ![菜单项只显示名称与 checkmark](after/macos-workspace-menu-light.png) |
| 项目切换列表 | 无标题栏项目切换入口，项目在 Sidebar | ![titlebar「项目」切换 Popover](after/macos-project-switcher-light.png) |
| 项目创建与导入 | 分散在团队 launcher Sidebar | ![Popover 内创建项目表单](after/macos-project-switcher-create-light.png) / ![Popover 内 GitHub 仓库与导入表单](after/macos-project-switcher-github-import-light.png) |
| 团队 launcher | Sidebar 直接显示项目列表 | ![团队 launcher Sidebar 只显示非项目状态提示](after/macos-team-launcher-light.png) |
| Dark | — | ![Dark 个人空间](after/macos-personal-home-dark.png) / ![Dark 项目切换列表](after/macos-project-switcher-dark.png) / ![Dark 团队 launcher](after/macos-team-launcher-dark.png) |

Before 截图来自改动前代码 `a288d4f8` 的 Debug App 与实际 Demo actor（隔离默认域）；After 来自本 Issue worktree 的最终 Debug App。两者均使用 `KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、同一 actor 与 Light 主题。

### 真实 App 交互走查

[macos-project-switcher-verify.swift](commands/macos-project-switcher-verify.swift) 在真实 Debug App 中完成 6 步操作：

1. 个人空间默认主页：Sidebar 无项目分组/项目行，titlebar 唯一 `project-switcher`；
2. 打开项目切换 Popover：加载 Launch Room、Customer Follow-up 与项目搜索；
3. 通过 Popover 显式打开 Launch Room：激活项目 Tab，Sidebar 仍无项目列表；
4. 再次通过 Popover 切换到 Customer Follow-up：项目切换成功；
5. 打开工作区切换菜单：可见区域仅显示名称与 checkmark，无角色/类型描述；
6. 切换到 Client Review 并打开新 Tab：团队 launcher Sidebar 显示非项目状态提示，不显示项目列表。

Light 与 Dark 两次走查均 `verification_passed=true`、`issue_count=0`：

- [Light 验证报告](after/verify-light.json)
- [Dark 验证报告](after/verify-dark.json)

补充人工检查（隔离 Demo 数据）：

- 在项目切换 Popover 的「创建项目」中创建并打开 `HIG Space` 成功，随后 `project-switcher` AX label 与项目 Tab 均更新为 `HIG Space`。
- 「GitHub 导入」入口成功加载 Demo Repository 列表、导入目标与提交表单；本轮未实际提交回填，也未改动既有导入实现。

## AX 审计

使用 `scripts/audit-macos-accessibility.swift` 审计真实 App 外部 AX tree：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Light · 项目切换 Popover 打开 | 278 | 23 | PASS — 0 issues / 0 duplicate IDs |
| Dark · 项目切换 Popover 打开 | 278 | 23 | PASS — 0 issues / 0 duplicate IDs |
| Light · Launch Room ready | 289 | 35 | PASS — 0 issues / 0 duplicate IDs |
| Dark · 团队 launcher | 251 | 12 | PASS — 0 issues / 0 duplicate IDs |

证据：[Light Popover](ax/macos-light-project-switcher.json)、[Dark Popover](ax/macos-dark-project-switcher.json)、[Light Ready](ax/macos-light-ready-project.json)、[Dark Team Launcher](ax/macos-dark-team-launcher.json)。

## 视觉夹具

- [personal-home Light](after/visual-fixtures/personal-home-1142-light.png)
- [personal-home Dark](after/visual-fixtures/personal-home-1142-dark.png)
- [personal-home Accessibility 3](after/visual-fixtures/personal-home-1142-accessibility3.png)
- [launcher 940 Light](after/visual-fixtures/launcher-940-light.png)

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Workspace 定向 tests | `WorkspaceIsolationTests` 16/16；`WorkspaceSwiftUISourceTests` 11/11；`ToolbarCompositionTests` 35/35 | [swift-test.txt](commands/swift-test.txt) |
| 全量 Swift tests | Core 371（19 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/swift-test.txt) |
| 视觉夹具 | `WorkspaceLauncherVisualTests` 3/3 | [visual-fixtures.txt](commands/visual-fixtures.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [mac-build.txt](commands/mac-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/ios-build.txt) |
| iOS Simulator 定向 UI | 3/3：个人空间主页/显式打开、二 Tab 项目启动器、项目切换器切换 Customer Follow-up | [ios-ui-tests.txt](commands/ios-ui-tests.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/check-r0.txt) |
| Spec / Docs | Spec governance OK；296 Markdown / 18 JSON | [spec-docs.txt](commands/spec-docs.txt) |
| CLI contract | `CLI contract checks passed` | [cli-contract.txt](commands/cli-contract.txt) |
| Issue 关系 | `PASS #591`，0 error / 0 warning | [issue-relations.txt](commands/issue-relations.txt) |
| `git diff --check` | PASS | 提交前检查 |

## 变更文件

- `Sources/KshiftUI/Workspace/WorkspaceSwitcherView.swift`：可见名称优先，移除角色/类型次级描述，保留 AX 语义。
- `Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift`：个人 Sidebar 仅保留工作视图。
- `Sources/KshiftUI/Workspace/MacWorkspaceShell.swift`：移除 Sidebar 项目浏览；titlebar 增加唯一 ProjectSwitcher；团队 launcher 使用非项目状态提示。
- `Sources/KshiftUI/KshiftRootView.swift`：精简 `MacWorkspaceLauncherShell` 构造。
- `Sources/KshiftUI/Workspace/ProjectSwitcherView.swift`：新增 `.titlebar` 样式、可见「项目」触发器与 hover 反馈。
- `Sources/KshiftUI/Workspace/ProjectLauncherView.swift`：名称优先的可见上下文；Popover 容器唯一 identifier。
- `Tests/KshiftCoreTests/WorkspaceSwiftUISourceTests.swift`、`ToolbarCompositionTests.swift`：更新结构与 identifier 契约。
- `Apps/KshiftIOSUITests/KshiftIOSUITests.swift`：项目切换器测试点击真实「打开 Customer Follow-up」按钮。
- `docs/specs/ui.md`：更新 Workspace / Project 信息架构与 QA 规则。

## 边界与未覆盖

- 不涉及 Workspace/Project 数据模型、服务端 RPC、权限或 JSON Schema；Capability catalog 与 UI mapping 无变化。
- 未运行全量 iOS UI suite、真机触控或 VoiceOver；运行了 3 个定向 iOS Simulator UI tests，且 iOS test target 全量编译通过。
- 本轮真实 App 走查验证了项目打开/切换、新建项目流程与 GitHub 导入入口渲染；未提交 GitHub 导入回填数据，该既有实现未修改。
- 未发布新版本、未替换本机 `/Users/wyz/Applications/Kshift.app`；本地安装仍为 v0.5.0。
- Worktree 与 branch 暂保留，等待 PR 合并、用户验收与清理批准。
