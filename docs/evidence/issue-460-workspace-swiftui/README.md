---
slug: /evidence/issue-460-workspace-swiftui
title: Issue #460 — macOS/iOS Workspace Switcher、管理与状态隔离
type: evidence
status: review
updated: "2026-12-18"
owner: "@wyz541"
keywords:
  - Workspace
  - SwiftUI
  - macOS
  - iOS
  - Accessibility
  - Evidence
description: 记录 Issue #460 的 Swift Core/FFI 映射、SwiftUI Workspace Switcher/Management、状态隔离、真实 App 截图、AX 审计与测试结果。
---

# Issue #460 — macOS/iOS Workspace Switcher、管理与状态隔离

## 结论

通过。Issue #460 在 `Sources/KshiftFFI`、`Sources/KshiftCore` 与 `Sources/KshiftUI` 完成 Workspace API 消费、默认个人 Workspace、Workspace Switcher、团队 Workspace 创建、成员/权限管理、Workspace 作用域的 Project/Tab/搜索/筛选隔离、草稿保护与权限撤销回退。未修改 Rust server/client/FFI 实现、Windows crates、Active Specs 或 `docs/contracts/workspace-v1.md`。

## 追踪

- Issue: [#460](https://github.com/Nea541/Kshift/issues/460)
- Parent Feature: [#457](https://github.com/Nea541/Kshift/issues/457)
- Decision: [#456](https://github.com/Nea541/Kshift/issues/456)
- Spec blocker: [#458](https://github.com/Nea541/Kshift/issues/458)
- Server/FFI blocker: [#459](https://github.com/Nea541/Kshift/issues/459)
- Parallel Windows delivery: [#461](https://github.com/Nea541/Kshift/issues/461) / PR #465（已合并至 `origin/main` `99b01cd2`）

本分支已在最终检查前 rebase 到 `origin/main` `99b01cd2`，保留 #461 的 8 个 Windows Workspace mappings 与 catalog UI exposure，合并后 `capabilities/ui-map.v1.json` 共 79 个 mappings（9 个 SwiftUI Workspace mappings + 8 个 Windows Workspace mappings + 既有兼容 mappings）。

- Active Spec: [Spec Index](../../specs/index.md)、[Domain](../../specs/domain.md)、[Architecture](../../specs/architecture.md)、[Integration](../../specs/integration.md)、[UI](../../specs/ui.md)
- Contract: [Workspace Contract v1](../../contracts/workspace-v1.md)

## Before / After

Before 图像均来自改动前的 `origin/main` 基线 `08aa98c3`，并保留原文件来源：

- macOS Light / Dark / Accessibility 3：复制自 `docs/evidence/macos-full-height-sidebar/` 的 main 基线图像（对应 feature commit `b4a99472`，在 base `08aa98c3` 中已存在）。
- iOS Light：复制自 `docs/evidence/project-tabs/ios-ui/ios-project-tabs.png`（在 base `08aa98c3` 中已存在）。

After 图像来自改动后的真实 Debug App（DemoKshiftClient，隔离偏好）：

| 场景 | Before | After | 结果 |
| --- | --- | --- | --- |
| macOS Light | [before-macos-light.png](before-macos-light.png) | [after-macos-light.png](after-macos-light.png) | 全高侧栏顶部新增 Workspace Switcher，位于 ProjectSwitcher 之上 |
| macOS Dark | [before-macos-dark.png](before-macos-dark.png) | [after-macos-dark.png](after-macos-dark.png) | Dark Mode 下名称、角色/类型语义、色点和 chevron 可读 |
| macOS Accessibility 3 | [before-macos-accessibility3.png](before-macos-accessibility3.png) | [after-macos-accessibility3.png](after-macos-accessibility3.png) | Workspace Switcher 无裁切，文本与角色语义仍可读 |
| macOS Workspace Menu | — | [after-macos-workspace-menu.png](after-macos-workspace-menu.png) | 个人置顶、当前项 checkmark/“已激活”，底部新建/管理入口 |
| macOS Personal Management | — | [after-macos-personal-management.png](after-macos-personal-management.png) | 原生 grouped Form；个人 Workspace 不提供添加成员 |
| macOS Team Workspace | — | [after-macos-team-workspace.png](after-macos-team-workspace.png) | 切换到 Launch Team 后只显示团队项目与任务 |
| macOS Team Management | — | [after-macos-team-management.png](after-macos-team-management.png) | General / Members / Permissions；成员角色与移除控件 |
| macOS New Workspace | — | [after-macos-create-workspace.png](after-macos-create-workspace.png) | 原生紧凑 sheet，名称与 `#RRGGBB` 颜色校验 |
| macOS Created Empty Workspace | — | [after-macos-created-empty-workspace.png](after-macos-created-empty-workspace.png) | 创建 `Release Ops` 后切换到新 Workspace，Switcher 仍可访问 |
| macOS Read-only Management | — | [after-macos-readonly-management.png](after-macos-readonly-management.png) | Member 角色显示只读横幅、成员目录限制与无写入口 |
| iOS Light | [before-ios-light.png](before-ios-light.png) | [after-ios-light.png](after-ios-light.png) | 项目标题区上方显示当前 Workspace Switcher |
| iOS Dark | — | [after-ios-dark.png](after-ios-dark.png) | Dark Mode 可读 |
| iOS Accessibility 3 | — | [after-ios-accessibility3.png](after-ios-accessibility3.png) | 大字号下 Workspace Switcher 无裁切 |
| iPad regular | — | [after-ipados-regular.png](after-ipados-regular.png) | Sidebar 项目入口顺序为 Workspace Switcher → ProjectSwitcher |

`after-macos-workspace-menu.png` 由真实主窗口截图与真实屏幕上 popover 像素合成（popover 的 alpha 形状取自 `CGWindowListCreateImage`）；所有截图尺寸、来源和 SHA-256 见 [screenshot-metrics.json](screenshot-metrics.json)。

## 实现范围

- `Sources/KshiftFFI/KshiftRustClient.swift`：新增 5 个 Workspace C ABI wrapper；`ErrorEnvelope`/`KshiftCFFIError` 解码 `workspace_id` 与 `current_workspace_version`。
- `Sources/KshiftCore`：新增 Workspace / WorkspaceMember / WorkspaceSnapshot / WorkspaceCommand 模型与输入校验；`KshiftClientProtocol` 增加 Workspace 方法；`DemoKshiftClient` 与 `RustClient` 实现严格 snake_case JSON 映射；`ProjectSummary.workspaceID` 兼容空字符串与缺失字段。
- `Sources/KshiftUI`：`WorkspaceModel` 管理 Workspace 列表、当前选择、按 actorID 的持久化、每 Workspace 的 Project/Tab/搜索/筛选恢复键、草稿确认与权限撤销回退；新增 `WorkspaceSwitcherView`、`WorkspaceManagementView` 与 `NewWorkspaceSheet`；Project Launcher/ProjectSwitcher 绑定当前 Workspace；受限项目显示服务端拒绝与恢复入口。
- `capabilities`：将 9 个 Workspace capability 的 SwiftUI `ui` exposure 更新为 `active`；新增 `swiftui.workspace.*` mappings，并保留旧 `project.list` / `project.create` compatibility mappings。

## Capability 与 UI Mapping

- Capability IDs：`workspace.list`、`workspace.projects.list`、`workspace.snapshot`、`workspace.member_candidates.search`、`workspace.create`、`workspace.update`、`workspace.member.upsert`、`workspace.member.remove`、`workspace.project.create`
- Catalog snapshot：`capabilities/catalog.v1.json @ ab4446881b98c4e5713e80cfaffdd56c70e14ccb4874ed59394bef1bcdbb9bee`；`python3 scripts/check_capability_catalog.py` 通过（78 capabilities，54 RPCs）
- SwiftUI mappings：`swiftui.workspace.list`、`swiftui.workspace.projects.list`、`swiftui.workspace.snapshot`、`swiftui.workspace.member_candidates.search`、`swiftui.workspace.create`、`swiftui.workspace.update`、`swiftui.workspace.member.upsert`、`swiftui.workspace.member.remove`、`swiftui.workspace.project.create`
- 写能力 adapter evidence 指向真实路径：`Sources/KshiftCore/RustClient.swift`、`Sources/KshiftFFI/KshiftRustClient.swift`、`crates/kshift-ffi/src/lib.rs`、`crates/kshift-ffi/src/command.rs`、`crates/kshift-contract/src/command_json.rs`

## 实际测试与构建

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Swift FFI tests | `CARGO_NET_OFFLINE=true make swift-test` | PASS：KshiftFFITests 5 passed；KshiftCoreTests 256 passed（13 intentional skips）；KshiftAdapterBoundaryTests 6 passed。日志见 [swift-test.txt](swift-test.txt) |
| macOS Debug build | `CARGO_NET_OFFLINE=true make mac-build` | PASS：`** BUILD SUCCEEDED **`。日志见 [mac-build.txt](mac-build.txt) |
| iOS Simulator Debug build | `CARGO_NET_OFFLINE=true make ios-build` | PASS：`** BUILD SUCCEEDED **`。日志见 [ios-build.txt](ios-build.txt) |
| iOS Project Tabs UI regression | `xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -derivedDataPath build/DerivedData test -only-testing:Kshift-iOS-PlannerUITests/KshiftProjectTabsUITests` | PASS：5 tests passed，0 failures。日志见 [ios-project-tabs-ui-tests.txt](ios-project-tabs-ui-tests.txt) |
| CLI contract compatibility | `bash scripts/test-cli-contract.sh` | PASS：`CLI contract checks passed`。日志见 [cli-contract.txt](cli-contract.txt) |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS：78 capabilities，54 RPCs。见 [capability-catalog.txt](capability-catalog.txt) |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS：2 platforms，79 mappings，15 exceptions（保留 #461 Windows mappings）。见 [ui-capability-boundaries.txt](ui-capability-boundaries.txt) |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS。见 [platform-boundaries.txt](platform-boundaries.txt) |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS：78 capabilities，54 RPCs，15 command variants，55 client methods，62 FFI symbols，21 utilities。见 [reverse-coverage.txt](reverse-coverage.txt) |
| R0 | `./scripts/check-r0.sh` | PASS。见 [r0.txt](r0.txt) |
| Whitespace | `git diff --check` | PASS（无输出）。见 [diff-check.txt](diff-check.txt) |

`cargo fmt` 未运行：本 Issue 没有修改任何 Rust 文件；若评审要求，可在合并前运行 `cargo fmt --all -- --check`。

## AX 与真实 App 交互

外部 AX 审计（`scripts/audit-macos-accessibility.swift`）对真实 Debug App 运行，结果均为 `audit_passed: true`、`issue_count: 0`、无重复 identifier：

- [ax-main.json](ax-main.json)：个人 Workspace 启动，`workspace-switcher` 210×44、`project-switcher`、`project-tabs`
- [ax-workspace-menu.json](ax-workspace-menu.json)：`workspace-switcher`、`workspace-switcher-menu`、`workspace-create-entry`、`workspace-manage-entry`
- [ax-personal-management.json](ax-personal-management.json)：个人 Workspace 管理
- [ax-team-workspace.json](ax-team-workspace.json)：切换到 Launch Team 后的主窗口
- [ax-team-management.json](ax-team-management.json)：团队管理、成员角色、移除、候选搜索与权限矩阵
- [ax-create-workspace.json](ax-create-workspace.json)：新建 Workspace sheet
- [ax-created-empty-workspace.json](ax-created-empty-workspace.json)：创建 Release Ops 后切换结果与可见 Switcher
- [ax-readonly-management.json](ax-readonly-management.json)：Client Review 的只读管理状态

实际交互结果见 [interaction-results.json](interaction-results.json)，包括：个人 Workspace 首次选择、Switcher 菜单、Launch Team 切换隔离、团队管理、真实 AX 输入创建 `Release Ops`、只读 Member 管理、iOS Light/Dark/Accessibility 3 与 iPad regular 截图。

未完成 UI 自动化的项目已记录在 `interaction-results.json`：外部 AXPress 对 NSAlert 确认按钮返回 `kAXErrorCannotComplete`，因此未用脚本完成成员移除/角色变更确认对话框的点击；最后 Owner、活跃任务、权限不足与版本冲突的中文错误路径由 `WorkspaceDemoClientTests` / `WorkspaceIsolationTests` 覆盖。

## Acceptance 回归修复

Issue #462 独立验收在真实 macOS Debug App 中发现：确认对话框关闭时 SwiftUI 通过 binding 将 `pendingRoleChange` / `memberPendingRemoval` 清空，异步确认方法随后读到 nil，导致成员角色变更与移除静默无操作。修复为从 `confirmationDialog(presenting:)` 捕获实际目标并传入 `confirmRoleChange(_:)` / `confirmRemoval(_:)`，并新增 `testMemberConfirmationActionsUsePresentedTargetAfterDialogDismissal` 回归测试（模拟对话框先清空状态，再执行异步确认）。修复后 `CARGO_NET_OFFLINE=true make swift-test` 全部通过，日志见 [confirmation-fix-swift-test.txt](confirmation-fix-swift-test.txt)。

## 未运行项与边界

- Windows gpui 构建/测试/UI 证据：本 PR 未运行；由已合并的 #461 / PR #465 交付并在本分支完整保留其 mappings。
- 真实 iOS/iPadOS 设备 VoiceOver 与物理设备：未运行；本环境只有 iOS Simulator 27.0，已运行模拟器截图与 XCTest。
- 真实服务端 live soak：未运行；本环境没有可用的认证 Kshift 服务端会话。Rust/FFI/Demo contract 映射由 Swift 单测与 #459 已合并服务端测试共同覆盖。
- 人工 UX 终态验收：未运行；由 #462 Acceptance / Issue owner 执行。
- `cargo fmt`：未运行；无 Rust 改动。
- Worktree 清理、PR 合并与 Issue 关闭：未执行；按边界保留给 Issue owner / reviewer。

## 工作区信息

- Base：`origin/main` `08aa98c3d9e55ff22011bd2fecac98b6adee4f93`（初始 worktree 基线）；最终 rebase 到 `origin/main` `99b01cd2`（#461 / PR #465 合并提交）
- Branch：`issue/460-workspace-swiftui`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-460-workspace-swiftui`
- PR：`Part of #460`（本证据随实现 PR 提交）
- SHA-256 manifest：[SHA256SUMS](SHA256SUMS)
