---
slug: /evidence/issue-625-workspace-settings-tabs
title: Issue #625 — 管理工作区与设置改为页面内 Tab
type: evidence
status: review
updated: "2026-12-27"
owner: "@wyz541"
keywords:
  - Workspace
  - Settings
  - Utility Tab
  - Apple HIG
  - SwiftUI
  - macOS
  - iOS
description: 将管理工作区与设置从模态 sheet 改为当前 Workspace 内的页面级 utility Tab，并记录模型、来源、视觉夹具与真实 App 验收证据。
---

# Issue #625 — 管理工作区与设置改为页面内 Tab

## 结论

PASS（utility Tab 模型与持久化、Swift source/unit tests、视觉夹具、macOS/iOS Debug build、真实 macOS App 交互与 AX audit 均通过；等待 PR 合并、用户 UX 终验与清理批准）。

原实现通过 sheet 打开「管理工作区」和「设置」，并存在「个人设置」内再次嵌套 sheet 的路径。新实现把两者改为当前 Workspace 内的页面级 utility Tab：与项目 Tab 共用顶部 Tab Bar 和全高 shell，但不绑定项目、不创建项目 `AppModel`，支持去重、关闭返回与重启/切换 Workspace 恢复。

## 设计决策与行为

- **摘要入口**：Workspace Switcher 的「管理工作区…」、侧栏齿轮与个人设置入口均改为 `workspace.openUtilityTab(...)`；正式应用不再用 sheet/popover 打开这两个管理面。
- **utility Tab 类型**：`WorkspaceUtilityTabKind` 包含 `settings` 与 `workspaceManagement`；每个 Workspace 每种最多一个 Tab，重复点击只激活已有 Tab。
- **Tab 表示**：utility Tab 使用 SF Symbol、清晰标题、当前选中态与关闭 x；稳定 AX identifier 为 `workspace-tab-settings`、`workspace-tab-management`。个人 Workspace 的 settings Tab 标题为「个人设置」，团队 Workspace 为「设置」。
- **页内内容**：
  - Settings Tab 复用 `KshiftAppSettingsView`；嵌入模式用原生 `List(.sidebar)` + 详情双栏，避免 `NavigationSplitView` 自动 sidebar toggle 覆盖自定义 Workspace Tab Bar；独立预览/Sheet fallback 仍保留原生 `NavigationSplitView`。嵌入模式不显示模态「完成」按钮。
  - Management Tab 复用 `WorkspaceManagementView` 原生 grouped `Form`、成员搜索/角色/移除确认、权限矩阵与只读语义；嵌入模式不套 `NavigationStack`、不显示模态「完成」、不使用 `.presentationSizing` / `.presentationDetents`。
  - 设置页内「管理个人空间…/管理工作区…」按钮只激活或创建 `workspaceManagement` Tab，不再打开嵌套 sheet。
- **上下文不变量**：utility Tab 不绑定项目、不创建 `AppModel`、不进入 project load/draft 路径；激活时保留当前 Workspace shell 与 side navigation/status 上下文。项目打开、个人工作视图切换与 `+` 始终切回或新建内容 Tab，不会把 utility Tab 原地绑定为项目。
- **生命周期**：关闭 utility Tab 只关闭 UI 会话并回到相邻项目/launcher Tab；全部 Tab 关闭时回退项目 launcher。版本化 `WorkspaceTabRecord` 新增可选 `utilityKind`，旧记录缺省 `nil` 且可正常解码；Tab 顺序、active Tab 与 Workspace 隔离在重启和 Workspace 切换后恢复。
- **苹果原生表面**：继续使用系统 sidebar / grouped Form / List / Divider / SF Symbols / 原生 control size；不添加渐变、玻璃卡片、粗描边或新一套样式。

## Before / After

### Before

旧版 `v0.6.0` 官方 App：Workspace Switcher →「管理工作区…」通过模态 sheet 呈现，`完成` 按钮与并排项目上下文形成弹层交互。

- [Before — 官方 v0.6.0 App 的「管理工作区」sheet](before/workspace-management-sheet.png)

### After — 视觉夹具

- Settings utility Tab:
  - [1142 Light](after/fixture-workspace-settings-tab-1142-light.png)
  - [940 Light](after/fixture-workspace-settings-tab-940-light.png)
  - [1142 Dark](after/fixture-workspace-settings-tab-1142-dark.png)
  - [1142 Accessibility 3](after/fixture-workspace-settings-tab-1142-accessibility3.png)
- Management utility Tab:
  - [1142 Light](after/fixture-workspace-management-tab-1142-light.png)
  - [940 Light](after/fixture-workspace-management-tab-940-light.png)
  - [1142 Dark](after/fixture-workspace-management-tab-1142-dark.png)
  - [1142 Accessibility 3](after/fixture-workspace-management-tab-1142-accessibility3.png)

### After — 真实 macOS App

- [真实 App：个人空间 Settings Tab](after/real-personal-settings-tab-1142-light.png)
- [真实 App：个人空间 Management Tab](after/real-personal-management-tab-1142-light.png)
- [真实 App：团队 Settings Tab 1142](after/real-team-settings-tab-1142-light.png)
- [真实 App：团队 Settings Tab 940](after/real-team-settings-tab-940-light.png)
- [真实 App：团队 Settings — Appearance](after/real-team-settings-appearance-tab.png)
- [真实 App：团队 Management Tab 1142](after/real-team-management-tab-1142-light.png)
- [真实 App：团队 Management Tab 940](after/real-team-management-tab-940-light.png)
- [真实 App：重启后恢复 Roadmap / 设置 / 管理工作区 Tabs](after/real-relaunch-settings-tab.png)

真实 App 使用 Demo client 与隔离 defaults suite（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`、`KSHIFT_PERSONAL_ONBOARDING=0`、`KSHIFT_WORKSPACE_GUIDE=0`、`KSHIFT_AUTO_UPDATE_CHECK=0`）。交互轨迹见 [runtime-interactions.txt](after/ax/runtime-interactions.txt)。

## 真实 App 验收结果

| 检查 | 结果 |
| --- | --- |
| 初始个人空间 Launcher | AX 258 elements / 15 interactive，0 issue / 0 duplicate / 0 missing — [initial.json](after/ax/initial.json) |
| 个人空间 Settings Tab | AX 295 elements / 22 interactive，0 issue / 0 duplicate / 0 missing；`workspace-tab-settings`、`settings-category-*`、`settings-manage-workspace` 可达；无 `AXSheet` / `AXToolbar` / `AXSplitGroup` — [personal-settings-tab.json](after/ax/personal-settings-tab.json) |
| Settings → Management Tab | AX 270 elements / 20 interactive，0 issue / 0 duplicate / 0 missing；`workspace-management-tab-content`、`workspace-name-field`、`workspace-members-list`、`workspace-permissions-matrix` 可达 — [personal-management-tab.json](after/ax/personal-management-tab.json) |
| Workspace Switcher → 管理工作区 | Menu 通过 `workspace-manage-entry` 打开 Management Tab；无 sheet；AX 268 elements / 18 interactive，0 issue / 0 duplicate / 0 missing — [management-from-switcher.json](after/ax/management-from-switcher.json) |
| Tab 去重与关闭 | 重复点击 settings 入口激活已有 Tab；关闭 Management 回 Settings；关闭 Settings 回个人空间 Launcher；关闭动作无重复 identifier |
| 团队 Workspace Settings | Launch Team 中标题为「设置」、不再显示「个人设置」；AX 288 elements / 17 interactive，0 issue — [team-settings-tab.json](after/ax/team-settings-tab.json) |
| 团队 Settings 子页 | 点击 `settings-category-appearance` 后 `settings-pane-appearance` 可达；AX 283 elements / 16 interactive，0 issue — [team-settings-appearance.json](after/ax/team-settings-appearance.json) |
| 团队 Workspace Management | Launch Team 的 General、成员列表、邀请成员与角色控件可达；见 [team-management-tab.txt](after/ax/team-management-tab.txt) |
| 新建项目 Tab | Management Tab 激活时点击 `new-project-tab`，新增并激活项目启动器；Settings / Management Tabs 保留且未被转换 |
| 重启恢复 | 使用同一 defaults suite 重启，Launch Team 恢复 Tab 顺序 Roadmap / 设置 / 管理工作区，active 为设置；AX 292 elements / 19 interactive，0 issue — [relaunch-utility-tabs.json](after/ax/relaunch-utility-tabs.json) |

## 实现摘要

- `Sources/KshiftUI/Workspace/WorkspaceModels.swift`
  - 新增 `WorkspaceUtilityTabKind`（settings / workspaceManagement）、title、SF Symbol 与 AX identifier。
  - `ProjectTabSession` 增加可选 `utilityKind`、`isUtility` 与非 launcher 判断；`WorkspaceTabRecord` 增加可选 `utilityKind`，旧编码缺省 `nil` 并可解码。
- `Sources/KshiftUI/Workspace/WorkspaceModel.swift`
  - 新增 `openUtilityTab`（去重、激活、持久化）、`settingsContextModel`（不改变 `activeModel` 语义）、utility tab 持久化/恢复与关闭回退。
  - `openProject(.currentTab)`、`openLauncherInCurrentTab` 与 `openPersonalWorkView` 对 utility Tab 做保护，避免原地绑定或丢弃草稿。
- `Sources/KshiftUI/Workspace/ProjectTabBar.swift`
  - utility Tab 使用 SF Symbol、动态标题（个人设置/设置/管理工作区）、稳定 identifier、选中态、关闭 x；项目 Tab 与新项目按钮保持原样。
- `Sources/KshiftUI/KshiftRootView.swift`、`Sources/KshiftUI/Workspace/MacWorkspaceShell.swift`
  - 在页面壳层内渲染 utility Tab；macOS regular 使用全高 `MacWorkspaceLauncherShell`，personal sidebar 保留工作视图与个人设置入口；team sidebar 显示 utility 状态；iOS regular/compact 复用相同内容。
- `Sources/KshiftUI/Workspace/WorkspaceSwitcherView.swift`、`Sources/KshiftUI/Settings/SettingsGearButton.swift`、`Sources/KshiftUI/Workspace/MacFullHeightSidebarView.swift`、`Sources/KshiftUI/SidebarView.swift`
  - 将管理入口、齿轮与个人设置入口切换为 `openUtilityTab`；移除对应 sheet 状态。
- `Sources/KshiftUI/Workspace/WorkspaceManagementView.swift`、`Sources/KshiftUI/Settings/KshiftAppSettingsView.swift`
  - 支持 `embeddedInTab`，移除嵌入态的模态完成按钮/弹层尺寸；Settings 嵌入态采用原生 `List(.sidebar)` + 详情双栏并避免 `NavigationSplitView` 自动 toolbar 覆盖 Tab Bar；设置内管理按钮路由到 Management Tab。
- `docs/specs/ui.md`
  - 更新 `UI-SET-001`、`UI-WS-001`、`UI-WS-012`、`UI-WS-014`、`UI-WS-015`、`UI-WS-023`，新增 `UI-WS-028` 与 `QA-UI-039`；Spec governance 当前 8 Active specs / 809 unique rules。

## 验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Workspace model | `WorkspaceModelTests` 15/15 | [workspace-model-tests.txt](commands/logs/workspace-model-tests.txt) |
| Workspace isolation | `WorkspaceIsolationTests` 35/35 | [workspace-isolation-tests.txt](commands/logs/workspace-isolation-tests.txt) |
| Source contract | `WorkspaceSwiftUISourceTests` 16/16 | [workspace-source-tests.txt](commands/logs/workspace-source-tests.txt) |
| Utility tab visual fixture | `testUtilityTabsRenderInPageAcrossThemesAndAccessibility` 1/1（Settings / Management × 1142 / 940 / Dark / Accessibility 3） | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 405 tests（23 skipped）/ Adapter 20 / FFI 5 / Swift Testing 7 tests in 2 suites，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed`（docs / JSON / slugs / spec / capability / platform / reverse 全部通过） | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 809 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | `310 Markdown files checked` / `18 JSON` / `307 unique slugs` | [docs.txt](commands/logs/docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / 15 command variants / 55 client methods / 62 FFI symbols / 21 utilities | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #625`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 不改变 Workspace/成员/权限规则、RPC、数据库合同、App Update 状态机或设置偏好键。
- 新建 Workspace 仍保持瞬时 sheet 表单，不在本 Issue 改成 Tab。
- 视觉夹具中的 Accessibility 3 图片使用现有 NSHostingView 捕获方式；真实 App 的 Light 窗口、AX 树与 940 最小宽度已额外通过真实 App 证据覆盖。
- 本轮未运行 live PostgreSQL/FFI integration；全量 Swift tests 在显式清理 launchd 遗留 KSHIFT 环境后运行，其中关联 live server 的测试按现有套件跳过。
- iOS 未运行全量 UI suite；macOS/iOS Debug build、共享 source/unit/visual 测试与真实 macOS App 已通过。
- Worktree 与 branch 暂保留，等待用户 UX 终验与 `@wyz541` 明确清理批准。
