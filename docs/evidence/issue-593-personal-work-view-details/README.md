---
slug: /evidence/issue-593-personal-work-view-details
title: Issue #593 — 个人空间工作视图复用项目工作视图模板
type: evidence
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - Personal Workspace
  - Work Views
  - Shared Template
  - Read-only Aggregate
  - macOS
  - iOS
  - Accessibility
description: 修复个人空间工作视图缺失内容并在 UX 返工中改为复用具体项目工作视图的同一 PlannerView 模板与真实组件，仅将数据源切换为个人 Workspace 的只读跨项目聚合。
---

# Issue #593 — 个人空间工作视图复用项目工作视图模板

## 结论

PASS（共享模板重构、只读聚合、定向与全量 Swift tests、macOS / iOS Debug build、iOS Simulator 定向 UI 回归、真实 macOS Light / Dark / Accessibility 3 走查、外部 AX audit 均通过；等待 PR 合并与用户 UX 终验）。

这轮 UX 返工解决的核心问题：

- 删除上一版独立的 `PersonalWorkspaceWorkView` 列表模板；它虽然能显示内容，但不是具体项目工作视图。
- 个人空间现在直接复用具体项目的同一模板链路：`MacWorkspaceShell` → `PlannerView` → `WorkspaceSearchModifier` / 日期、筛选、排序、密度与视图控制 → `BoardView` / `WorkListView` / `PeopleScheduleView` / `CalendarView`。
- 具体项目与个人空间只差两件事：
  1. **数据源不同**：个人空间将当前 Workspace 内可访问个人项目的 `ProjectSnapshot` 合并为只读聚合 `AppModel`；任务仍保留原 `projectID` 与原项目名，工作列表按真实项目来源展示，看板/日历/人员排期复用同一投影逻辑。
  2. **写权限不同**：个人聚合模型 `isReadOnlyAggregate=true`，新建、编辑、删除、拖拽、状态切换、项目审计、计划深度与 GitHub 写入入口隐藏或禁用；任务详情改为只读模式。
- 加载、无项目、无任务、全部失败、部分失败与重试只作为同一模板顶部的非阻塞状态条出现，不替换模板主体。
- `personal-work-view-<mode>` 挂在共享模板最外层；模式切换时由 `AppModel.viewMode` 驱动 identifier 同步更新。

## Before / After

### Before — 第一次修复前

选中个人空间的工作视图后，右侧仍停留在项目启动器，没有展示对应的个人工作视图：

- [Before — 选择工作视图后仍显示项目启动器](before/personal-work-view-before.png)

本轮 UX 返工前的独立个人聚合模板也不是项目工作视图，已按反馈删除；现在由下方的共享项目模板替代。

### After — 真实 macOS App（共享项目模板）

Light 模式完整交互链：

- [初始个人空间主页](after/macos-light-initial-home.png)
- [人员排期 — 复用 PeopleScheduleView](after/macos-light-detail-people_schedule.png)
- [工作列表 — 复用 WorkListView](after/macos-light-detail-work_list.png)
- [看板 — 复用 BoardView](after/macos-light-detail-board.png)
- [日历 — 复用 CalendarView](after/macos-light-detail-calendar.png)
- [显式打开项目继承待应用日历模式](after/macos-light-explicit-project-applies-calendar.png)
- [显式打开项目后返回个人空间主页](after/macos-light-returned-personal-home.png)
- [存在未激活就绪项目时仍显示个人看板模板](after/macos-light-board-with-inactive-ready-project.png)

Dark 与 Accessibility 3：

- [Dark — 人员排期](after/macos-dark-detail-people_schedule.png)
- [Dark — 工作列表](after/macos-dark-detail-work_list.png)
- [Dark — 看板](after/macos-dark-detail-board.png)
- [Dark — 日历](after/macos-dark-detail-calendar.png)
- [Accessibility 3 — 人员排期](after/macos-accessibility3-detail-people_schedule.png)
- [Accessibility 3 — 工作列表](after/macos-accessibility3-detail-work_list.png)
- [Accessibility 3 — 看板](after/macos-accessibility3-detail-board.png)
- [Accessibility 3 — 日历](after/macos-accessibility3-detail-calendar.png)

机器可读走查报告（每项 8 个快照、0 issue，且四种模式分别命中 `people-schedule-view` / `work-list-view` / `board-view` / `calendar-view`）：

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
  - 新增 `personalWorkModel`、`personalWorkListSession` 与稳定聚合 `tabID`。
  - 并行读取当前 Workspace 可访问项目快照，按 project revision 缓存，并把合并结果同步给只读聚合 `AppModel`。
  - Workspace 切换 / 权限撤销时清空聚合模型与缓存。
  - 显式打开项目时以聚合模型当前 `viewMode` 应用待应用模式，而不是沿用最早点击的旧模式。
- `Sources/KshiftUI/AppModel.swift`
  - 新增 `isReadOnlyAggregate` 与 `applyWorkspaceAggregate(...)`。
  - 合并任务、人员、审计，生成临时 Workspace 聚合快照；保留每个任务原项目 ID 供工作列表来源与任务归属使用。
  - `refresh()` 委托给 Workspace 聚合刷新；`send/saveTask/deleteTask/requestDelete/newTaskDraft/presentNewTask` 在聚合模式一律只读；不注册重复提醒。
- `Sources/KshiftUI/WorkList/AppModel+WorkList.swift`、`WorkListSession.swift`
  - 聚合 `WorkItem` 保留原始 `projectID` 与项目名；个人空间 WorkList 首次进入使用“全部事项”初始查询，避免只能看到空 Discussion 列表。
- `Sources/KshiftUI/KshiftRootView.swift`
  - 删除独立个人工作视图分支；个人工作视图直接渲染 `ProjectWorkspaceContentView`。
  - 共享模板最外层按 `model.viewMode` 输出 `personal-work-view-<mode>`；模式切换时新视图身份重新建立，修复 AX identifier 缓存滞留。
  - 项目级新建、审计、计划深度、GitHub 写入口在只读聚合模型下隐藏；个人状态条在同一模板内显示加载、空、失败与重试。
- `Sources/KshiftUI/BoardView.swift`、`TaskCard.swift`、`PeopleSchedule/*`、`CalendarView.swift`、`CalendarTimelineView.swift`、`TaskDetailView.swift`、`TaskEditorView.swift`
  - 复用现有组件并补齐只读降级：状态切换、拖拽、drop、双击新建、编辑菜单、删除与重排时不接收写入；任务详情进入只读编辑展示。
- `docs/specs/ui.md`
  - 更新 `UI-WS-001`、`UI-WS-021`、`UI-WS-022`、`QA-UI-035`：明确个人空间必须复用项目工作视图模板与真实组件，禁止第二套列表模板。

## AX 审计

使用 `scripts/audit-macos-accessibility.swift` 审计真实 App 外部 AX tree（当前状态为个人看板模板 + 一个未激活就绪项目 Tab）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Light · personal board template | 285 | 29 | PASS — 0 issue / 无重复应用 identifier |
| Dark · personal board template | 286 | 29 | PASS — 0 issue / 无重复应用 identifier |
| Accessibility 3 · personal board template | 286 | 29 | PASS — 0 issue / 无重复应用 identifier |

证据：[Light](after/ax/macos-light-board.json)、[Dark](after/ax/macos-dark-board.json)、[Accessibility 3](after/ax/macos-accessibility3-board.json)。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 定向 tests | `BoardTaskCardPresentationTests` 8/8、`ToolbarCompositionTests` 35/35、`WorkspaceIsolationTests` 21/21、`WorkspaceSwiftUISourceTests` 12/12，共 76/76 | [targeted-tests.txt](commands/logs/targeted-tests.txt) |
| 可视化夹具 | `WorkspaceLauncherVisualTests/testPersonalWorkspaceWorkViewsRenderAggregateDetails` 1/1 | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 378（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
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

真实 App 走查命令源码：[macos-personal-work-view-details-verify.swift](commands/macos-personal-work-view-details-verify.swift)。

## 边界与未覆盖

- 不涉及服务端 RPC、数据库 schema、Capability catalog、CLI 或 UI capability mapping；Capability 合同为不适用（客户端只读聚合，无协议或产品能力新增）。
- 个人聚合视图不允许跨项目写入；所有写入都在显式打开的项目上下文中完成。任务详情在个人聚合模型下以只读模式展示。
- 未运行全量 iOS UI suite、真机触控或 VoiceOver；运行了 macOS / iOS Debug build 和 3 个定向 iOS Simulator UI 回归。
- 未发布新版本、未替换 `/Users/wyz/Applications/Kshift.app`；当前安装版本保持 v0.5.0，后续按 KS-RELEASE 流程发布。
- Worktree 与 branch 暂保留，等待 PR 合并、用户验收与清理批准。
