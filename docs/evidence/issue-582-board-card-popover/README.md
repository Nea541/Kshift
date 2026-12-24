---
slug: /evidence/issue-582-board-card-popover
title: Issue #582 — 看板任务卡单击使用锚定的 Quick Edit Popover
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Board
  - Popover
  - Quick Edit
  - Apple HIG
  - Task Card
description: 记录看板任务卡主点击从完整详情 Sheet 修正为卡片锚定 Quick Edit Popover 的 Before/After、真实 App、AX、iOS UI 与测试证据。
---

# Issue #582 — 看板任务卡单击使用锚定的 Quick Edit Popover

## 结论

PASS（实现、真实 macOS App、AX、iOS Simulator UI、全量 Swift tests、macOS / iOS Debug build 与静态门禁已通过；等待 PR 合并和 UX 终态验收）。

看板任务卡单击现在与日历任务条、排期列表保持一致：直接打开锚定在卡片上的共享 Quick Edit Popover，不再跳过轻量编辑直接进入完整详情 Sheet。显式「查看历史和详情」菜单与「查看详情」辅助功能动作仍打开完整任务详情 Sheet。

## 根因与修正

- 根因：`TaskCard` 已经挂载 `.taskEditorPopover(model: model, draft: $editDraft)`，但主 `.onTapGesture` 与默认 `.accessibilityAction` 仍调用 `model.presentDetails(task)`，因此打开的是根级详情 Sheet，与 Active Spec `UI-EDIT-001` 冲突。
- 修正：
  - `TaskCard` 主点击改为 `openQuickEditor()`，仅写入卡片自己的 `editDraft = model.editDraft(for: task)`。
  - 右键菜单与更多菜单的「编辑」复用同一个 `openQuickEditor()`。
  - 默认辅助功能动作改为打开 Quick Edit Popover；新增命名动作 `查看详情` 打开完整 Sheet。
  - 保留上下文菜单「查看历史和详情」、完成按钮、备注按钮、状态拖拽及原生 `.taskEditorPopover` 的 `.rect(.bounds)` 锚定。
- Active Spec：`docs/specs/ui.md` 的 `UI-EDIT-001` 已明确要求 board task card 单击打开 anchored quick-edit Popover，并保留显式详情入口；本 Bug 不需要修改 Spec。
- 合同与 Capability：无协议、JSON Schema、catalog 或 UI mapping 变更。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 单击看板任务卡 `Ship brief` | ![Card click opens detail Sheet](before/macos-card-click-opens-sheet-light.png) | ![Card click opens anchored Quick Edit Popover](after/macos-card-click-popover-light.png) |
| 显式「查看历史和详情」入口 | 既有详情 Sheet | ![Explicit detail entry still opens Sheet](after/macos-explicit-details-light.png) |
| Dark | — | ![Dark anchored Popover](after/macos-card-click-popover-dark.png) |
| Accessibility 3 | — | ![AX3 anchored Popover](after/macos-card-click-popover-accessibility3.png) |

Before 来自 main `v0.4.1` 的 macOS Debug App；After 来自本 Issue worktree 的最终 macOS Debug App。两者都使用 bundled `DemoKshiftClient`（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`、`KSHIFT_INITIAL_VIEW_MODE=board`），并通过真实 `CGEvent` 左键点击卡片内容中心触发。After 可看到系统 Popover 箭头直接指向 `Ship brief` 卡片边界。

视觉夹具：

- [board-1142-light.png](after/fixture/board-1142-light.png)
- [board-1142-dark.png](after/fixture/board-1142-dark.png)
- [board-1142-accessibility3.png](after/fixture/board-1142-accessibility3.png)
- [board-1440-light.png](after/fixture/board-1440-light.png)
- [board-940-light.png](after/fixture/board-940-light.png)

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| Before · 单击 `Ship brief` 卡片 | `task-editor-popover` 不存在，`task-detail` 打开；证据：[macos-card-click-observe.json](before/macos-card-click-observe.json)。 |
| After · Light / Dark / macOS Accessibility 3 单击卡片 | 三次均打开 `task-editor-popover`，且 `task-detail` 未打开；证据见 `after/macos-card-click-popover-*.json`。 |
| After · 取消 Popover，右键卡片选择「查看历史和详情」 | Popover 关闭，上下文菜单出现该项，完整 `task-detail` Sheet 打开；证据：[macos-explicit-details.json](after/macos-explicit-details.json)。 |
| After · 辅助功能动作 | 卡片暴露默认 `AXPress` 以及命名 `查看详情` 动作；命名动作保留完整详情路径。 |

## AX 审计

使用 `scripts/audit-macos-accessibility.swift` 在真实 Debug App 的 Popover 打开状态下审计外部 AX tree：

| 审计 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Light + anchored Popover | 378 | 77 | PASS — 0 issues / 0 duplicate identifiers |
| Dark + anchored Popover | 378 | 77 | PASS — 0 issues / 0 duplicate identifiers |
| Accessibility 3 + anchored Popover | 378 | 77 | PASS — 0 issues / 0 duplicate identifiers |

证据：[Light](ax/macos-card-click-popover-light.json)、[Dark](ax/macos-card-click-popover-dark.json)、[Accessibility 3](ax/macos-card-click-popover-accessibility3.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `KSHIFT_FFI_PATH=... swift test --filter BoardTaskCardPresentationTests` | PASS — 8/8（含新增主点击 / 显式详情契约测试） |
| `env -u KSHIFT_ENDPOINT ... make swift-test` | PASS — FFI 5；Core 366（19 skipped）；Adapter 20；Swift Testing 7；0 failures |
| `KSHIFT_BOARD_HIG_VISUAL_DIR=... swift test --filter BoardHIGVisualTests` | PASS — 1/1，生成 5 张 Light / Dark / AX3 / 宽度夹具 |
| `make mac-build` | PASS — `BUILD SUCCEEDED` |
| `make ios-build` | PASS — `BUILD SUCCEEDED` |
| iOS Simulator UI：`testBoardTaskClickOpensAnchoredEditor` + `testEditTaskUsesAnchoredPopover` | PASS — 2/2（iPhone 18 Pro，iOS 27.0） |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 specs / 746 unique rules |
| `python3 scripts/check_docs.py` | PASS |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/check-platform-boundaries.sh` | PASS |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 582` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

完整命令结论位于 [commands/verification-summary.txt](commands/verification-summary.txt)。

## 变更文件

- `Sources/KshiftUI/TaskCard.swift`
  - 主点击、辅助功能默认动作、上下文菜单和更多菜单统一走 `openQuickEditor()`。
  - 保留显式详情菜单与命名 AX 动作。
- `Tests/KshiftCoreTests/BoardTaskCardPresentationTests.swift`
  - 新增主点击打开本地 Popover、禁用 Sheet、保留显式详情及不写根级 `editorDraft` 的源码契约测试。
- `Apps/KshiftIOSUITests/KshiftIOSUITests.swift`
  - 看板卡片单击测试在关闭 Popover 后继续验证「任务操作 → 查看历史和详情」仍进入完整详情 Sheet。

## 环境说明与未覆盖

- 真实 macOS 走查使用本 Issue Debug App 与 bundled `DemoKshiftClient`，不依赖 PostgreSQL / 远端服务；隔离的 `KSHIFT_RESET_PLANNER_VIEW_STATE=1` 默认域避免污染用户偏好。
- iOS Simulator Debug build 与两项目标 UI tests 通过；全量 iOS UI suite 与真机触控 / VoiceOver / 物理设备 DPI 未运行。
- 探索回归时观察到既有 `testBoardNotesOpenReadableMarkdownAtAccessibilitySize` 在本机 iPhone 18 Pro / Accessibility 3 视口下，备注按钮位于视口下方且原测试的单次 swipe 未将其滚入可点击区而失败；本 diff 未修改卡片布局、备注按钮或该测试，该问题应单独追踪，不用于证明本次点击路径。
- Worktree 与 branch 暂保留，等待 PR 合并、证据迁移、清理批准和 `@wyz541` UX 终态验收。
