---
slug: /evidence/issue-593-personal-work-view-details
title: Issue #593 — 个人空间工作视图选中后显示只读聚合详情
type: evidence
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - Personal Workspace
  - Work Views
  - WorkspaceModel
  - Project Snapshot
  - macOS
  - iOS
  - Accessibility
description: 修复个人空间选中人员排期、工作列表、看板或日历后右侧仍显示项目启动器的问题，并记录只读跨项目聚合详情、边界态、真实 macOS Before/After、AX 与跨平台构建证据。
---

# Issue #593 — 个人空间工作视图选中后显示只读聚合详情

## 结论

PASS（实现、定向与全量 Swift tests、macOS / iOS Debug build、定向 iOS UI 回归、真实 macOS Light / Dark / Accessibility 3 走查、外部 AX audit、R0 与文档门禁均通过；等待 PR 合并与 UX 终态验收）。

补齐后的个人空间规则：

- 个人空间主页显示项目概览时，点击「人员排期 / 工作列表 / 看板 / 日历」不再停留在项目启动器，而是立即在右侧显示对应 `personal-work-view-<mode>` 只读聚合详情。
- 聚合详情从当前个人 Workspace 内可访问个人项目的 `ProjectSnapshot` 并行读取，不创建、不打开、不切换任何项目 Tab。
  - 人员排期：按人员分组，并保留未分配组。
  - 工作列表：按项目分组。
  - 看板：按任务状态分列，标准宽度完整显示四列；窄窗口保底 210pt 并横向滚动。
  - 日历：按日期与时间块排序展示。
- 聚合读取支持项目 revision 缓存、并行刷新、完全失败、部分失败、无项目、无任务、重试和 Workspace 切换/权限撤销清理；部分失败保留成功项目。
- 当前已有就绪项目 Tab 时，点击工作视图仍只更新该活动项目的 `viewMode`；显式打开项目时继续应用待应用的个人工作视图模式。
- 若当前个人空间 Tab 为 `launcher / restricted / unavailable / failed`，只要存在待应用个人工作视图，右侧统一显示个人聚合详情，避免选中态与内容错位。

## Before / After

### Before

选中「人员排期」后，左侧高亮但右侧仍是「打开项目 / Launch Room」项目启动器：

- [Before — 个人空间工作视图无详情](before/personal-work-view-before.png)

### After — 真实 macOS App

Light 模式完整交互链：

- [初始个人空间主页](after/macos-light-initial-home.png)
- [人员排期聚合详情](after/macos-light-detail-people_schedule.png)
- [工作列表聚合详情](after/macos-light-detail-work_list.png)
- [看板聚合详情（四列完整可见）](after/macos-light-detail-board.png)
- [日历聚合详情](after/macos-light-detail-calendar.png)
- [显式打开项目继承待应用日历模式](after/macos-light-explicit-project-applies-calendar.png)
- [显式打开项目后新建个人空间主页](after/macos-light-returned-personal-home.png)
- [存在未激活就绪项目时仍显示个人看板详情](after/macos-light-board-with-inactive-ready-project.png)

Dark 与 Accessibility 3：

- [Dark — 人员排期](after/macos-dark-detail-people_schedule.png)
- [Dark — 看板](after/macos-dark-detail-board.png)
- [Dark — 未激活就绪项目下的个人看板](after/macos-dark-board-with-inactive-ready-project.png)
- [Accessibility 3 — 人员排期](after/macos-accessibility3-detail-people_schedule.png)
- [Accessibility 3 — 看板](after/macos-accessibility3-detail-board.png)

机器可读走查报告（每项 8 个快照、0 issue）：

- [Light verify](after/verify-light.json)
- [Dark verify](after/verify-dark.json)
- [Accessibility 3 verify](after/verify-accessibility3.json)

### 视觉夹具

- [人员排期 Light](after/visual-fixtures/personal-work-people_schedule-1142-light.png)
- [工作列表 Light](after/visual-fixtures/personal-work-work_list-1142-light.png)
- [看板 Light](after/visual-fixtures/personal-work-board-1142-light.png)
- [日历 Light](after/visual-fixtures/personal-work-calendar-1142-light.png)
- [人员排期 Dark](after/visual-fixtures/personal-work-people_schedule-1142-dark.png)
- [人员排期 Accessibility 3](after/visual-fixtures/personal-work-people_schedule-1142-accessibility3.png)

## 实现摘要

- `Sources/KshiftUI/Workspace/WorkspaceModel.swift`
  - 新增 `personalWorkSnapshots`、`isLoadingPersonalWork`、`personalWorkLoadMessage`。
  - `loadPersonalWorkSnapshots(force:)` 通过 `withTaskGroup` 并行读取当前 Workspace 可访问项目快照，按 project revision 缓存，并在 generation 不匹配或 Workspace 已切换时丢弃过期结果。
  - `openPersonalWorkView` 在无就绪项目时记录待应用模式并加载聚合详情；切换 Workspace/权限撤销时清空缓存、详情、错误与 loading 状态。
- `Sources/KshiftUI/Workspace/PersonalWorkspaceWorkView.swift`
  - 新增四种只读聚合视图、统一 Header、刷新、加载、空、全部失败、部分失败与重试状态。
  - 所有视图只读取快照，不包含任何任务写入、删除或命令执行路径。
- `Sources/KshiftUI/KshiftRootView.swift`
  - 个人 Workspace 存在待应用工作视图时统一渲染 `PersonalWorkspaceWorkView`，不再只覆盖 `.launcher` 分支。
- `Tests/KshiftCoreTests/WorkspaceIsolationTests.swift`
  - 覆盖并行聚合、不打开项目、缓存、部分失败重试、全部失败、Workspace 切换清空、权限撤销清空、就绪项目只更新 `viewMode`。
- `Tests/KshiftCoreTests/WorkspaceSwiftUISourceTests.swift`、`WorkspaceLauncherVisualTests.swift`
  - 覆盖只读契约、identifier、视图结构和四种工作视图视觉夹具。
- `docs/specs/ui.md`
  - 更新 `UI-WS-001`、`UI-WS-021`、`UI-WS-022`、`QA-UI-035`，明确个人工作视图聚合详情宿主语义与验收范围。

## AX 审计

使用 `scripts/audit-macos-accessibility.swift` 审计真实 App 外部 AX tree（当前状态为个人看板详情 + 一个未激活就绪项目 Tab）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Light · personal board detail | 270 | 17 | PASS — 0 issue / 无重复应用 identifier |
| Dark · personal board detail | 271 | 17 | PASS — 0 issue / 无重复应用 identifier |
| Accessibility 3 · personal board detail | 271 | 17 | PASS — 0 issue / 无重复应用 identifier |

证据：[Light](after/ax/macos-light-board.json)、[Dark](after/ax/macos-dark-board.json)、[Accessibility 3](after/ax/macos-accessibility3-board.json)。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 定向 tests | `WorkspaceIsolationTests` 20/20；`WorkspaceSwiftUISourceTests` 12/12，共 32/32 | [targeted-tests.txt](commands/logs/targeted-tests.txt) |
| 可视化夹具 | `WorkspaceLauncherVisualTests/testPersonalWorkspaceWorkViewsRenderAggregateDetails` 1/1 | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 377（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [mac-build.txt](commands/logs/mac-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| iOS Simulator UI 回归 | 3/3：个人空间独立性、项目启动器第二 Tab、其他项目审计空态 | [ios-ui-tests.txt](commands/logs/ios-ui-tests.txt) |
| 真实 macOS 走查 | Light / Dark / Accessibility 3 各 8 个快照，均为 `verification_passed=true`、0 issue | [verify-light.json](after/verify-light.json)、[verify-dark.json](after/verify-dark.json)、[verify-accessibility3.json](after/verify-accessibility3.json) |
| 外部 AX audit | 3 个场景全部通过，0 issue，无重复应用 identifier | [Light](commands/logs/ax-light.txt)、[Dark](commands/logs/ax-dark.txt)、[Accessibility 3](commands/logs/ax-accessibility3.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 747 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | Markdown / JSON / slug 校验通过 | [check-docs.txt](commands/logs/check-docs.txt) |
| CLI contract | `CLI contract checks passed` | [cli-contract.txt](commands/logs/cli-contract.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Capability catalog | 78 capabilities / 54 RPCs，hash `1aad5259317ec4c76aaa4a7139d8320ff8b02b175200ef6ae32404c8c4e8393f` | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / 15 command variants / 55 client methods / 62 FFI symbols / 21 utilities | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #593`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| `git diff --check` | PASS | 提交前检查 |

真实 App 走查命令源码：[macos-personal-work-view-details-verify.swift](commands/macos-personal-work-view-details-verify.swift)。

## 边界与未覆盖

- 不涉及服务端 RPC、数据库 schema、Capability catalog、CLI 或 UI capability mapping；Capability 合同为不适用（客户端只读聚合，无协议或产品能力新增）。
- 个人聚合详情是跨项目只读投影，不提供跨项目写入；任务修改仍在显式打开的项目上下文中进行。
- 未运行全量 iOS UI suite、真机触控或 VoiceOver；运行了 macOS / iOS Debug build 和 3 个定向 iOS Simulator UI 回归。
- 未发布新版本、未替换 `/Users/wyz/Applications/Kshift.app`；当前安装版本保持 v0.5.0，后续按 KS-RELEASE 流程发布。
- Worktree 与 branch 暂保留，等待 PR 合并、用户验收与清理批准。
