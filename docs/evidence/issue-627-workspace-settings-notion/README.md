---
slug: /evidence/issue-627-workspace-settings-notion
title: Issue #627 — 按 Notion 心智重构工作区设置编辑与成员邀请
type: evidence
status: review
updated: "2026-12-28"
owner: "@wyz541"
keywords:
  - Workspace
  - Members
  - Invitation
  - Notion
  - Apple HIG
  - SwiftUI
  - macOS
  - iOS
description: 让 Workspace General 明确可编辑、让团队 Workspace 的成员搜索与邀请可直接完成，并为个人空间提供创建或切换团队工作区的可执行路径。
---

# Issue #627 — 按 Notion 心智重构工作区设置编辑与成员邀请

## 结论

PASS（Active Spec、模型单测、Swift source contract、视觉夹具、macOS / iOS Debug build、真实 macOS App 交互与外部 AX audit 均通过；等待 PR 合并、用户 UX 终验与清理批准）。

本次修复了管理工作区“看起来只读、无法修改、无法邀请成员”的交互问题，同时保持既有领域边界：个人空间只保留唯一 Owner，不伪造成员；真实成员邀请发生在团队工作区，继续通过服务端权威命令校验和写入。

## 问题与决策

- **General 必须明显可编辑**：名称使用带边框的原生 `TextField`，颜色改为带色点的命名 `Picker`；「保存更改」「撤销」始终可见，按草稿与权威 snapshot 的真实差异启用，并在无变更 / 保存中视觉置灰。保存继续调用 `workspace.update`。
- **团队邀请必须可完成**：成员区提供带边框搜索、候选用户列表、原生角色 `Picker`、动态主按钮；未选候选时按钮禁用并显示提示，选中后显示「邀请 <姓名> 加入」。邀请继续调用 `workspace.member.upsert`，成功后才更新成员和候选列表。
- **个人空间不再停在死路**：保留“仅你本人使用”的领域事实，但提供「打开 <团队> 并邀请成员」和「新建团队工作区…」入口；切换或创建成功后直接打开目标团队的 Management Tab。含未保存草稿的切换仍先走现有确认对话框。
- **Notion 对齐而非 Web 胶囊化**：继续使用原生 grouped `Form` / `Section` / `LabeledContent` / `Picker` / `Button` / SF Symbols，不增加渐变、毛玻璃、大圆角卡片或假邀请入口；成员行去掉与右侧角色控件重复的角色副标题。

## Spec 与范围

- KS-UI：更新 `UI-WS-015`、`UI-WS-016`、`UI-WS-017`、`QA-UI-036`，新增 `QA-UI-040`。
- 不改变 `FR-WS-004` / `FR-WS-007`；个人空间仍不支持成员写入，团队邀请仍只针对已有 active Kshift 账号。
- 不新增或修改 protobuf、JSON Schema、数据库 schema 或 capability catalog；复用既有 `workspace.update`、`workspace.member_candidates.search`、`workspace.member.upsert`、`workspace.member.remove`。`capabilities/ui-map.v1.json` 仅同步既有 `swiftui.workspace.create`、`swiftui.workspace.update`、`swiftui.workspace.member.upsert` 的 surface 说明，不新增 mapping id、不改变 capability 绑定或 markers。

## 实现变更

- `Sources/KshiftUI/Workspace/WorkspaceManagementView.swift`
  - General：原生可编辑名称、命名颜色 Picker、常驻 Save/Undo、muted disabled state、撤销重置、按字段反馈。
  - Personal Members：保留 Owner-only 说明，新增打开可管理团队、处理多个团队的原生 Menu、新建团队工作区 CTA。
  - Team Members：搜索、候选选择、原生角色 Picker、动态邀请按钮、上下文相关空态与中文成功反馈；成员行减少重复角色文本。
- `Sources/KshiftUI/Workspace/WorkspaceModel.swift`
  - 新增受控 `switchWorkspaceForManagement`；若切换被未保存草稿门禁拦截，确认后继续打开团队 Management Tab。
- `Sources/KshiftUI/Workspace/WorkspaceModels.swift`
  - 新增命名 `WorkspaceColorOption` palette 与自定义当前颜色保留逻辑。
- `Sources/KshiftUI/Workspace/WorkspaceSwitcherView.swift`
  - New Workspace sheet 复用命名颜色 Picker；创建后回调调用方进入 Management Tab。
- `Tests/KshiftCoreTests/WorkspaceIsolationTests.swift`、`WorkspaceSwiftUISourceTests.swift`、`WorkspaceLauncherVisualTests.swift`
  - 覆盖 dirty/cancel、个人空间 CTA、草稿确认后的 Management 恢复、团队候选邀请、source contract 与 1142 / 940 / Dark / Accessibility 3 视觉夹具。

## 视觉证据

| Before | After |
| --- | --- |
| [个人空间只读式设置](before/workspace-management-personal-before.png) | [个人空间可编辑 General + 团队 CTA](after/real-personal-management-editable.png) |
| - | [修改中：保存/撤销已启用](after/real-personal-management-dirty.png) |
| - | [保存成功并同步 Switcher / Tab](after/real-personal-management-saved.png) |
| - | [多个可管理团队的入口](after/real-personal-management-multiple-teams.png) |
| - | [新建团队 sheet](after/real-new-team-sheet.png) |
| - | [创建成功后自动进入团队 Management Tab](after/real-created-team-management.png) |
| - | [未选择候选：邀请按钮禁用](after/real-team-management-invite-disabled.png) |
| - | [已选择候选与角色：邀请按钮激活](after/real-team-management-ready-invite.png) |
| - | [邀请成功与状态反馈](after/real-team-management-invited.png) |
| - | [成员列表刷新并显示新成员](after/real-team-management-member-added.png) |

视觉夹具位于 `fixtures/`，覆盖 Team Management 的 1142 Light、940 Light、1142 Dark、1142 Accessibility 3，以及 Utility Tab 对应宽度/主题组合。

## 验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Swift 全量测试 | 409 tests / 24 skipped / 0 failures；Adapter 20；Swift Testing 7 tests in 2 suites；0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 定向 Workspace 单测 | 75 tests / 0 failures（含本 Issue 新增 dirty/cancel、CTA、草稿确认与邀请测试） | `swift-test.txt` |
| 视觉夹具 | 2 tests / 0 failures；Team Management 1142/940/Dark/Accessibility 3 + Utility Tab fixtures | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| 真实 macOS App 交互 | 个人空间编辑/撤销/保存、团队搜索/选人/角色/邀请、个人 CTA 创建团队并自动进入 Management Tab；见 [runtime-interactions.txt](after/ax/runtime-interactions.txt) | 实机截图与下方 AX audit |
| 外部 AX audit — 个人管理 | 275 elements / 29 interactive / 0 issues / 0 duplicates / 0 missing | [personal-management.json](after/ax/personal-management.json) |
| 外部 AX audit — 团队管理 | 283 elements / 28 interactive / 0 issues / 0 duplicates / 0 missing | [team-management.json](after/ax/team-management.json) |
| R0 / 文档 / Spec governance / Capability / Platform / Reverse | 见 `commands/logs/check-r0.txt` 与各独立日志 | [check-r0.txt](commands/logs/check-r0.txt) |
| Issue relations | 见 `commands/logs/issue-relations.txt` | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Worktree audit | 合并前审计记录于 Issue；清理批准前不移除 Worktree | Issue #627 |

## 边界与未覆盖

- 本轮未重新运行 live PostgreSQL / FFI integration；本次是 SwiftUI + WorkspaceModel 交互修复，服务端写入命令与数据库约束沿用既有实现和既有集成覆盖。
- iOS 已通过 Debug build 与共享 SwiftUI source contract / visual fixture；未在模拟器上执行独立交互录屏。
- 真实 macOS App 使用 Demo client 与隔离 defaults suite 验证交互和 AX；Demo client 是内存态，跨进程数据持久化以生产服务端权威命令为准，本证据不把 Demo 重启当作数据库持久化证明。
- 未发布新 Release、未替换 `~/Applications/Kshift.app`。

## Worktree

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-627-workspace-settings-notion`
- Branch：`issue/627-workspace-settings-notion`
- Base：`origin/main` `487a1729b43892c5b2c1929d13c50515efd922fb`
- Cleanup approval：待 `@wyz541` 明确批准；未执行 worktree / branch 清理。
