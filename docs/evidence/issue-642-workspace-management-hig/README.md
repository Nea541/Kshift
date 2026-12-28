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
description: 重构 Workspace Management 的通用、成员与权限区域，移除常驻保存/撤销条与全宽 CTA，改为原生自动保存、导航行和渐进披露 Popover。
---

# Issue #642 — 按 Apple HIG 重构工作区设置页

## 结论

PASS（Active Spec、定向与全量 Swift 测试、视觉夹具、macOS / iOS Debug build、真实 macOS App 交互与外部 AX audit 均通过；等待 PR 合并、用户 UX 终验与 Worktree 清理批准）。

本次将 Workspace Management 从“设置卡片上堆叠保存条与主 CTA、权限长文常驻”的 Web-like 结构，重构为 Apple 原生 grouped Form 行为：General 自动保存、可编辑名称 leading 对齐并保留系统 focus ring、成员区原生导航与紧凑次级操作、权限按需披露。

## 问题与决策

- **General 自动保存**：删除「保存更改 / 撤销」底部按钮条。可编辑名称使用 leading 文本对齐并保留原生 focus ring，trailing 仅用于只读值；名称在 Return 或失焦时提交，颜色 Picker 选择后立即保存；保存队列支持串行/合并，失败保留草稿并显示可重试错误，成功同步 Switcher、项目 Tab 与设置状态。
- **个人成员区去 CTA 化**：保留「个人空间仅你本人使用」事实行，将可管理团队工作区改为原生导航行（色点、名称、说明、trailing chevron），「新建团队工作区…」收敛为紧凑 `.bordered` 次级按钮。
- **权限渐进披露**：General 不再重复「当前角色」；个人空间仅显示一条当前角色摘要，不常驻完整角色矩阵；团队空间提供 `workspace-permissions-disclosure` 原生 Popover，内部使用 `workspace-permissions-matrix` 展示四类角色能力与项目角色摘要。
- **保持领域与权限不变量**：个人空间仍只有 Owner，团队角色授权、成员邀请、移除确认、最后 Owner 保护和服务端权威语义不变。

## Spec 与合同

- KS-UI：更新 `UI-SET-001`、`UI-WS-015`、`UI-WS-016`、`QA-UI-040`。
- Capability mapping：更新 `swiftui.workspace.update` 的 surface 描述与 `workspace-general-saved-hint` marker；不新增 capability id。
- 不改 `kshift.v1`、服务端命令、数据库 schema 或 `capabilities/catalog.v1.json`。
- 后续链接邀请与 Sign in with Apple 交互仍由 `#635` 承接；本次只提供可复用的原生设置布局。

## 实现变更

- `Sources/KshiftUI/Workspace/WorkspaceManagementView.swift`
  - General：移除常驻保存/撤销条；新增 `saveGeneralName` / `saveGeneralColor` 自动保存队列与 `workspace-general-*` 状态/重试；保留版本冲突与非法输入草稿。
  - Personal Members：原生团队导航行、紧凑创建按钮、原生 Section footer。
  - Permissions：当前角色摘要行、团队空间 disclosure + Popover、个人空间单行摘要。
  - 成员操作刷新快照时保留未提交的 General 草稿，避免交互间丢稿。
- `Tests/KshiftCoreTests/WorkspaceIsolationTests.swift`
  - 覆盖名称/颜色独立自动保存、非法名称保留、冲突刷新后重试成功与草稿保留。
- `Tests/KshiftCoreTests/WorkspaceSwiftUISourceTests.swift`
  - 更新源合同，断言移除旧 Save/Undo 与全宽 CTA，新增自动保存、导航行、权限 disclosure/Popover identifiers，并锁定可编辑 TextField 的 leading 对齐。
- `docs/specs/ui.md`、`capabilities/ui-map.v1.json`
  - 同步当前规则与 capability mapping。

## 视觉证据

| Before | After |
| --- | --- |
| [旧版：常驻保存/撤销、全宽成员 CTA、权限长文](before/personal-management-before.png) | [新版：原生 General / 成员导航行 / 权限摘要](after/real-personal-management.png) |
| - | [聚焦态：可编辑文本 leading 对齐 + 原生 focus ring](after/real-personal-management-focused.png) |
| - | [名称自动保存并同步 Switcher/Tab](after/real-personal-management-autosaved.png) |
| - | [颜色选择后自动保存](after/real-personal-management-color-autosaved.png) |
| - | [团队 Management 与权限披露入口](after/real-team-management.png) |
| - | [角色与项目权限 Popover](after/real-team-permissions-popover.png) |

视觉夹具位于 `fixtures/`，覆盖个人与团队 Management 的 1142 Light、1142 Dark、1142 Accessibility 3、940 Light。

## 验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Swift 全量测试 | KshiftCoreTests：410 executed / 24 skipped / 0 failures；Adapter 20/20；Swift Testing 9 tests in 3 suites；0 failures。Live server/FFI 与未设置视觉目录的 fixture 按设计跳过 | [swift-test.txt](commands/logs/swift-test.txt) |
| 定向 WorkspaceIsolationTests | 39 tests / 0 failures，含自动保存、非法草稿、冲突重试与成员回归 | [swift-test.txt](commands/logs/swift-test.txt) |
| 定向 WorkspaceSwiftUISourceTests | 16 tests / 0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 视觉夹具 | 2 tests / 0 failures；输出个人与团队 Light/Dark/Accessibility 3/940 共 8 张 | [personal](commands/logs/visual-fixtures-personal.txt)、[team](commands/logs/visual-fixtures-team.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| 真实 macOS App 交互 | 名称/颜色自动保存、个人→团队导航行、权限 Popover、切换回个人恢复 Tab；见运行时记录 | [runtime-interactions.txt](after/ax/runtime-interactions.txt) |
| 外部 AX audit — 个人管理 | 263 elements / 20 interactive / 0 issues / 0 duplicate / 0 missing | [ax-personal.json](accessibility/ax-personal.json) |
| 外部 AX audit — 团队权限 Popover | 294 elements / 28 interactive / 0 issues / 0 duplicate / 0 missing | [ax-team-popover.json](accessibility/ax-team-popover.json) |
| R0 / Spec governance / Capability / Platform / Reverse | `R0 checks passed`（含 UI mapping 81 mappings / 15 exceptions） | [check-r0.txt](commands/logs/check-r0.txt) |
| Issue relations | `PASS #642`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Worktree audit | 当前 Issue Worktree 处于 active/dirty 开发态，预期保留至合并与清理批准 | [worktree-audit.txt](commands/logs/worktree-audit.txt) |

## 边界与未覆盖

- 本次为 SwiftUI 交互与布局重构，不修改服务端、数据库或 `kshift.v1` 合同；因此未重新运行 PostgreSQL / live server 集成。
- 全量 Swift 测试运行时已显式移除环境中的 `KSHIFT_ENDPOINT`，需要真实服务的 Live FFI / PostgreSQL 用例未运行（按测试条件跳过）；此前的环境变量触发失败不计入本次结论。
- iOS 通过 Debug build、共享 SwiftUI 源码合同与 macOS 视觉夹具覆盖；未在 iOS Simulator 执行独立交互录屏。
- 真实 macOS App 使用 Demo client 与隔离 `UserDefaults` suite；不把内存态 Demo 当作服务端持久化证明。
- 未发布新 Release、未替换 `~/Applications/Kshift.app`。

## Worktree

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-642-workspace-management-hig`
- Branch：`issue/642-workspace-management-hig`
- Base：`origin/main` @ `fcf958ee7818eeb8533763a9ff54c737a17b24af`
- Cleanup approval：待 `@wyz541` 明确批准；未执行 Worktree / branch 清理。
