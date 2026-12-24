---
slug: /evidence/issue-584-remove-planner-table
title: Issue #584 — 删除顶层规划视图中的表格模式
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Apple HIG
  - PlannerViewMode
  - Board
  - Calendar
  - Work List
  - Migration
description: 记录从 Kshift 顶层规划视图删除表格模式、兼容旧偏好回退，并保留 Work List Table 布局的 Before/After、AX、iOS UI 与测试证据。
---

# Issue #584 — 删除顶层规划视图中的表格模式

## 结论

PASS（实现、真实 macOS App、AX、iOS Simulator UI、全量 Swift tests、macOS / iOS Debug build 与静态门禁已通过；等待 PR 合并和 UX 终态验收）。

顶层「表格」已从 `PlannerViewMode`、侧栏、视图切换器、macOS「规划」菜单与 `⌘5` 快捷键中移除。`TaskTableView` 和表格专用 `BulkActionBar` 已删除；旧偏好中的 `viewMode=table` 安全回退到 `.peopleSchedule`，旧 `viewScrollAnchors` 中的 `table` 条目被过滤。Work List 内部的 `WorkListLayout.table` / `WorkTableLayout` 与后端批量更新能力按范围保留。

## 根因与修正

- 根因：`PlannerViewMode` 同时承载顶层规划视图模式，但设计方向已收敛到待办 / 日历 / 笔记以及人员排期、工作列表、看板、日历四个次级视图；顶层 `.table` 造成重复入口与无效批量浮层。
- 实现：
  - `PlannerViewMode` 仅保留 `peopleSchedule`、`workList`、`board`、`calendar`。
  - `PlannerView`、`KshiftRootView`、`KshiftMacOSApp` 删除表格分支、macOS Command-5、`BulkActionBar` 浮层与选择命令。
  - 删除 `Sources/KshiftUI/TaskTableView.swift`（含表格专用 `TaskTableRow` 与 `BulkActionBar`）。
  - `PlannerViewPreferences` 改为兼容解码：旧 `table` 视图回退 `.peopleSchedule`，`viewScrollAnchors` 过滤旧 `table` 条目并保留其余有效锚点；同时兼容对象与 Swift 写入的交替数组格式。
- Active Spec：
  - `docs/specs/ui.md` 新增 `UI-PPL-054`，更新 `UI-EDIT-001`、`UI-DOC-001`、`UI-DOC-010`、`UI-PPL-001`、`UI-PPL-026`、`UI-PPL-053`、`QA-UI-034`。
  - `docs/specs/core.md`、`docs/specs/domain.md` 同步移除顶层表格要求并写入兼容回退。
  - `docs/MVP.md` 移除 `TaskTableView` 映射，并将批量栏说明收敛为冲突提示。
- 合同与 Capability：不涉及协议、JSON Schema、catalog、CLI 或 UI mapping 变更；服务端 `BatchUpdateTasksCommand` 保留。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| macOS Light · 顶层工作视图侧栏 | ![Before five planner modes including table](before/macos-planner-table-mode-light.png) | ![After four planner modes without table](after/macos-planner-table-mode-light.png) |
| macOS Dark | — | ![After Dark without table](after/macos-planner-table-mode-dark.png) |
| Accessibility 3 | — | ![After Accessibility 3 without table](after/macos-planner-table-mode-accessibility3.png) |

Before 来自 main `v0.4.1` 的 macOS Debug App；After 来自本 Issue worktree 的最终 macOS Debug App。两者均使用 bundled `DemoKshiftClient`（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`、`KSHIFT_INITIAL_VIEW_MODE=board`）。Before 侧栏显示 5 个工作视图，其中包含「表格」；After Light / Dark / AX3 均只显示人员排期、工作列表、看板、日历 4 项。

## 真实 App 走查

| 检查 | 实际结果 |
| --- | --- |
| Before · macOS 侧栏与「规划」菜单 | 检测到 `sidebar-view-mode-board/calendar/people_schedule/table/work_list` 五项；`table_titled_element_count=2`（侧栏「表格」与 AXMenuItem「表格」）。证据：[before JSON](before/macos-planner-table-mode-light.json)。 |
| After · macOS 侧栏 | 精确检测到 `sidebar-view-mode-board/calendar/people_schedule/work_list` 四项；`sidebar-view-mode-table` 不存在。证据：[Light](after/macos-planner-table-mode-light.json)、[Dark](after/macos-planner-table-mode-dark.json)、[Accessibility 3](after/macos-planner-table-mode-accessibility3.json)。 |
| After · 表格表面清理 | `table_surface_identifiers=[]`，`table_titled_element_count=0`；不存在 `table-view` / `table-task-*` / `table-edit-task-*` / `sidebar-view-mode-table`。 |
| After · 旧偏好迁移 | `TableViewRemovalTests` 以 `{"viewMode":"table","viewScrollAnchors":["table","legacy-task","board","board-task","calendar","2026-12-24"]}` 解码，得到 `.peopleSchedule` 与仅 `board` / `calendar` 锚点。 |
| iOS 入口回归 | `testRemovedPlannerTableModeIsNotExposed` 确认看板加载后不存在「表格」按钮、`table-view` 与 `sidebar-view-mode-table`。 |

## AX 审计

使用 `scripts/audit-macos-accessibility.swift` 在真实 Debug App 上审计外部 AX tree：

| 审计 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Before Light（含表格入口） | 298 | 37 | PASS — 0 issues / 0 duplicate identifiers |
| After Light | 293 | 36 | PASS — 0 issues / 0 duplicate identifiers |
| After Dark | 293 | 36 | PASS — 0 issues / 0 duplicate identifiers |
| After Accessibility 3 | 293 | 36 | PASS — 0 issues / 0 duplicate identifiers |

证据：[Before](ax/macos-before-light.json)、[After Light](ax/macos-after-light.json)、[After Dark](ax/macos-after-dark.json)、[After AX3](ax/macos-after-accessibility3.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `KSHIFT_FFI_PATH=... swift test --filter TableViewRemovalTests` | PASS — 3/3（模式列表、旧偏好迁移、源码/菜单/文件删除契约） |
| `env -u KSHIFT_ENDPOINT ... make swift-test` | PASS — FFI 5；Core 369（19 skipped）；Adapter 20；Swift Testing 7；0 failures |
| `make mac-build` | PASS — `BUILD SUCCEEDED` |
| `make ios-build` | PASS — `BUILD SUCCEEDED` |
| iOS Simulator UI：表格移除 + 看板卡片 + 编辑器 | PASS — 3/3（iPhone 18 Pro，iOS 27.0） |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 specs / 747 unique rules |
| `python3 scripts/check_docs.py` | PASS — 292 Markdown / 18 JSON / 289 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/check-platform-boundaries.sh` | PASS |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 584` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

完整命令结论位于 [commands/verification-summary.txt](commands/verification-summary.txt)。

## 变更文件

- `Sources/KshiftUI/AppModel.swift`：删除 `PlannerViewMode.table` 及标题/符号。
- `Sources/KshiftUI/PlannerView.swift`、`Sources/KshiftUI/KshiftRootView.swift`：删除 table 分支、日期导航条件与 `BulkActionBar` 浮层。
- `Sources/KshiftUI/PlannerViewPreferences.swift`：增加旧模式和旧锚点的兼容解码。
- `Apps/KshiftMacOS/KshiftMacOSApp.swift`：删除「表格」菜单、`⌘5`、表格专用选择命令。
- 删除 `Sources/KshiftUI/TaskTableView.swift`。
- `Tests/KshiftCoreTests/TableViewRemovalTests.swift`：新增模式、迁移、源码与菜单契约测试。
- `Tests/KshiftCoreTests/ProjectNaturalDateTests.swift`、`WorkspaceModelTests.swift`：替换已删除模式的测试夹具。
- `Apps/KshiftIOSUITests/KshiftIOSUITests.swift`：删除表格行测试，新增表格入口缺失回归。
- `docs/specs/ui.md`、`docs/specs/core.md`、`docs/specs/domain.md`、`docs/MVP.md`：同步删除与迁移规则。

## 环境说明与未覆盖

- 真实 macOS 走查使用本 Issue Debug App 与 bundled `DemoKshiftClient`，不依赖 PostgreSQL / 远端服务；`KSHIFT_RESET_PLANNER_VIEW_STATE=1` 使用隔离默认域。
- iOS Simulator 使用 iPhone 18 Pro / iOS 27.0；全量 iOS UI suite、真机触控 / VoiceOver / 物理设备 DPI 未运行，本轮运行 3 个定向 UI tests。
- Work List 内部 Table 布局与批量更新服务端合同按 Issue 非目标保留；后续如果也需移除 Work List Table，应建立独立 Task 并更新 `UI-WORK-001` / `UI-WORK-006`。
- Worktree 与 branch 暂保留，等待 PR 合并、证据迁移、清理批准和 `@wyz541` UX 终态验收。
