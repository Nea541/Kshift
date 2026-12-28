---
slug: /evidence/issue-642-workspace-management-hig
title: Issue #642 — 按 Apple HIG 重构工作区设置页
type: evidence
status: review
updated: "2026-12-28"
owner: "@wyz541"
keywords:
  - Workspace
  - Settings
  - Apple HIG
  - SwiftUI
  - Accessibility
  - Autosave
  - Sheet
description: 重构 Workspace Management 的 General、Members、Permissions 与团队 utility Tab 壳层，移除常驻保存条、空白侧栏和内联邀请表单。
---

# Issue #642 — 按 Apple HIG 重构工作区设置页

## 结论

PASS（Active Spec、全量与定向 Swift 测试、视觉夹具、macOS / iOS Debug build、真实 macOS App 交互与外部 AX audit 均通过；等待 PR 最终 CI、用户 UX 终验与 Worktree 清理批准）。

本次将 Workspace Management 收敛为可预测的 Apple 原生设置体验：General 自动保存且可编辑文本 leading 对齐；团队 utility Tab 不再显示空白占位侧栏；成员区只保留成员行与一个紧凑邀请入口，邀请流程进入独立原生 sheet；权限按需在 Popover 中披露。

## 问题与决策

- **General 自动保存与文本语义**：删除底部常驻「保存更改 / 撤销」按钮条。名称在 Return 或失焦时提交，颜色 Picker 选择后立即保存；可编辑文本使用 leading 对齐并保留系统 focus ring，trailing 仅用于只读值；保存队列支持串行/合并，失败保留草稿并显示可重试错误，成功同步所有 Workspace 入口。
- **团队 utility Tab 去除空白侧栏**：team Workspace 的 `settings` / `workspaceManagement` utility Tab 不再渲染「管理工作区」空白占位侧栏，改为隐藏侧栏并在标题栏左侧保留唯一紧凑 Workspace Switcher；关闭 utility Tab 后恢复原侧栏与内容上下文。personal Workspace 继续保留其有效的工作视图侧栏。
- **跨 Workspace 状态隔离**：Tab 内容按 `tab.id` 重建，切换 Launch Team ↔ 个人空间时不得复用上一 Workspace 的 `WorkspaceManagementModel`；避免标题已经切换但表单内容仍显示上一 Workspace。
- **成员邀请去内联化**：主管理页不再渲染搜索框、候选列表、角色 Picker、提示文案和禁用邀请按钮。成员区只保留成员行与一个紧凑 `workspace-invite-open` 行；点击后打开原生 `WorkspaceMemberInviteSheet`，sheet 内集中呈现搜索、候选选择、角色与单一确认动作；成功 dismiss 并刷新成员列表，取消/失败保持可恢复状态。
- **权限渐进披露**：General 不再重复「当前角色」；个人空间只保留单行当前角色摘要，不展示完整角色矩阵；团队空间通过 `workspace-permissions-disclosure` 原点打开 Popover（`workspace-permissions-matrix`）查看角色能力与项目角色摘要。
- **保持领域与权限不变量**：个人空间仍只有 Owner；团队角色授权、成员邀请、移除确认、最后 Owner 保护和服务端权威语义不变。

## Spec 与合同

- KS-UI：更新 `UI-SET-001`、`UI-WS-015`、`UI-WS-016`、`UI-WS-028`、`QA-UI-039`、`QA-UI-040`。
- Capability mapping：更新 `swiftui.workspace.update` 的 surface 描述与 `workspace-general-saved-hint` marker；不新增 capability id。
- 不改 `kshift.v1`、服务端命令、数据库 schema 或 `capabilities/catalog.v1.json`。
- 链接邀请与 Sign in with Apple 交互继续由 `#635` 承接；在 `#635` 落地前，现有账号选择能力只作为独立原生成员邀请 sheet 中的过渡流程，不再占据主管理页。

## 实现变更

- `Sources/KshiftUI/Workspace/WorkspaceManagementView.swift`
  - General：移除常驻保存/撤销条；`saveGeneralName` / `saveGeneralColor` 自动保存队列与 `workspace-general-*` 状态/重试；可编辑名称 leading 对齐并保留系统 focus ring；失败/冲突保留草稿并支持重试。
  - Personal Members：原生团队导航行、紧凑创建按钮、原生的 Section footer。
  - Team Members：只保留成员行与 `workspace-invite-open` 行；`WorkspaceMemberInviteSheet` 承载搜索、候选、角色和确认动作。
  - Permissions：当前角色摘要行、团队空间 disclosure + Popover、个人空间单行摘要。
  - 成员操作刷新快照时保留未提交 General 草稿。
- `Sources/KshiftUI/Workspace/MacWorkspaceShell.swift`
  - team utility Tab 自动隐藏空占位侧栏，标题栏保留紧凑 `WorkspaceSwitcherButton`；personal 保留原侧栏。
- `Sources/KshiftUI/KshiftRootView.swift`
  - `WorkspaceTabContentView` 使用 `.id(tab.id)` 隔离跨 Workspace 的 Tab 内容状态。
- `Tests/KshiftCoreTests/WorkspaceIsolationTests.swift`、`WorkspaceSwiftUISourceTests.swift`
  - 覆盖名称/颜色自动保存、非法草稿、冲突重试、leading 对齐、移除空白侧栏、紧凑标题栏 switcher、隐藏内联邀请 composer 与原生 sheet 入口。
- `docs/specs/ui.md`、`capabilities/ui-map.v1.json`
  - 同步当前规则与 capability mapping。

## 视觉证据

| Before | After |
| --- | --- |
| [旧版：常驻保存/撤销、全宽成员 CTA、权限长文](before/personal-management-before.png) | [新版：个人空间管理与工作视图侧栏](after/real-personal-management.png) |
| - | [聚焦态：可编辑文本 leading 对齐 + 原生 focus ring](after/real-personal-management-focused.png) |
| - | [名称自动保存并同步 Switcher/Tab](after/real-personal-management-autosaved.png) |
| - | [颜色选择后自动保存](after/real-personal-management-color-autosaved.png) |
| - | [团队 Management：无空侧栏、紧凑标题栏 Switcher](after/real-team-management.png) |
| - | [独立原生邀请成员 Sheet](after/real-team-invite-sheet.png) |
| - | [选择成员后单一主动作](after/real-team-invite-selected.png) |
| - | [邀请成功、Sheet 关闭并刷新成员列表](after/real-team-invite-success.png) |
| - | [角色与项目权限 Popover](after/real-team-permissions-popover.png) |

视觉夹具位于 `fixtures/`，覆盖个人与团队 Management 的 1142 Light、1142 Dark、1142 Accessibility 3、940 Light。

## 验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Swift 全量测试 | KshiftCoreTests：410 executed / 24 skipped / 0 failures；Adapter 20/20；Swift Testing 9 tests in 3 suites；0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 定向 WorkspaceIsolationTests | 39 tests / 0 failures，含自动保存、非法草稿、冲突重试、成员邀请与 Workspace 切换回归 | [swift-test.txt](commands/logs/swift-test.txt) |
| 定向 WorkspaceSwiftUISourceTests | 16 tests / 0 failures，含 leading 对齐、无空侧栏、紧凑 switcher、邀请 sheet 源合同 | [swift-test.txt](commands/logs/swift-test.txt) |
| 视觉夹具 | 2 tests / 0 failures；输出个人与团队 Light/Dark/Accessibility 3/940 共 8 张 | [personal](commands/logs/visual-fixtures-personal.txt)、[team](commands/logs/visual-fixtures-team.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| 真实 macOS App 交互 | 自动保存、leading 对齐焦点态、个人↔团队切换不串台、无空侧栏、邀请 sheet 选择与成功刷新、权限 Popover | [runtime-interactions.txt](after/ax/runtime-interactions.txt) |
| 外部 AX audit — 个人管理 | 263 elements / 20 interactive / 0 issues / 0 duplicate / 0 missing | [ax-personal.json](accessibility/ax-personal.json) |
| 外部 AX audit — 团队管理 | 262 elements / 20 interactive / 0 issues / 0 duplicate / 0 missing | [ax-team.json](accessibility/ax-team.json) |
| 外部 AX audit — 邀请 Sheet | 269 elements / 25 interactive / 0 issues / 0 duplicate / 0 missing | [ax-invite-sheet.json](accessibility/ax-invite-sheet.json) |
| R0 / Spec governance / Capability / Platform / Reverse | `R0 checks passed`（含 UI mapping 81 mappings / 15 exceptions） | [check-r0.txt](commands/logs/check-r0.txt) |
| Issue relations | `PASS #642`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Worktree audit | 开发期 Worktree 状态记录；清理待合并后批准 | [worktree-audit.txt](commands/logs/worktree-audit.txt) |

## 边界与未覆盖

- 本次为 SwiftUI 交互、壳层与布局重构，不修改服务端、数据库或 `kshift.v1` 合同；因此未重新运行 PostgreSQL / live server 集成。
- 全量 Swift 测试运行时显式移除环境中的 `KSHIFT_ENDPOINT`，需要真实服务的 Live FFI / PostgreSQL 用例未运行（按测试条件跳过）。
- 链接邀请协议已具备 Core / client / FFI 合同，但服务端实现与 macOS/iOS 链接邀请 UI 仍由 `#633`、`#634`、`#635` 承接；当前成员邀请 sheet 是过渡流程，不声称完成链接邀请能力。
- iOS 通过 Debug build、共享 SwiftUI 源合同与 macOS 视觉夹具覆盖；未在 iOS Simulator 执行独立交互录屏。
- 真实 macOS App 使用 Demo client 与隔离 `UserDefaults` suite；不把内存态 Demo 当作服务端持久化证明。
- 未发布新 Release、未替换 `~/Applications/Kshift.app`。

## Worktree

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-642-workspace-management-hig`
- Branch：`issue/642-workspace-management-hig`
- Base：`origin/main` @ `fcf958ee7818eeb8533763a9ff54c737a17b24af`
- Cleanup approval：待 `@wyz541` 明确批准；未执行 Worktree / branch 清理。
