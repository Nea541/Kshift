---
slug: /evidence/issue-522-calendar-double-click-card
title: Issue #522 — 日历空白区域双击创建、草稿任务卡片与卡片锚定编辑器
type: evidence
status: review
updated: "2026-12-23"
owner: "@wyz541"
keywords:
  - Calendar
  - Double Click
  - Draft Card
  - Popover
  - HIG
description: 记录空白时段 / 全天带单击不再创建任务，双击立即生成草稿任务卡片并把 TaskEditor Popover 锚定到草稿卡片的真实 App、AX、测试和构建证据。
---

# Issue #522 — 日历空白区域双击创建、草稿任务卡片与卡片锚定编辑器

## 结论

PASS（本地实现、真实 App 走查、AX audit、全量 Swift tests、macOS / iOS Debug build 与静态门禁已通过；等待 PR 合并与 `@wyz541` UX 终态验收）。

日历空白小时格与全天带的创建交互已改为类似 macOS 原生 Calendar 的流程：**单击不创建；双击才创建草稿任务卡片；TaskEditor Popover 锚定到草稿任务卡片而不是空白坐标；保存后草稿卡片由权威任务卡片替换；取消、Escape 或外部关闭后草稿卡片与 Popover 同时清理。**

## 根因与修正

- **根因**：`CalendarTimelineView.blankSlotLayer` 使用 `SpatialTapGesture` 单击即弹 `newTimedEventDraft`；全天带使用透明 `Button` 单击即弹 `newAllDayDraft`。两种情况都直接用 `UnitPoint` 把 Popover 指向空白点击坐标，网格里没有任何草稿任务卡片。
- **修正**：
  - 空白小时格改为 `SpatialTapGesture(count: 2, coordinateSpace: .named(timeSpaceName))`；只有双击才触发 `createTimedDraft`，按 15 分钟吸附并复用 `TaskEventSchedulePolicy.defaultDurationMinutes`（60 分钟）。
  - 全天带改为双击透明创建表面（同时保留 native AX button action / identifier），不再使用鼠标单击 Button；双击调用 `createAllDayDraft(for:)` 并强制全天。
  - 移除 `newTimedEventAnchor` / `newAllDayAnchor` 与 `.point(...)` 锚点；新增 `PlannerCalendarDraftTimeBlock` 与 `PlannerCalendarAllDayDraftChip` 两种草稿任务卡片，直接渲染在所选日期/时间（或全天列）。
  - 草稿卡片沿用当前选中聚焦态优先级底板和优先级色条，状态图标保留状态语义；TaskEditor Popover 通过草稿卡片上的 `.taskEditorPopover(...)` 以 `.rect(.bounds)` 锚定。
  - 草稿仅存在于 `TaskDraft` 本地状态，未保存前不写入权威快照；保存后 Popover dismiss 使绑定归零，权威任务进入投影后替换草稿；取消 / Escape / 点击外部同样清空绑定并移除草稿卡片。
  - 全天带在有草稿时临时增加 28pt 高度并将已有任务摘要收拢为可见项 + `+N` 菜单，保证草稿卡片与全部既有全天任务都可访问。
- **同步文档**：更新 `docs/specs/ui.md` 的 `UI-CAL-011`、`UI-CAL-017`、`QA-UI-030`。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 空白时段交互 | ![Before blank area popover](before/blank-area-current-popover.png) | 单击无操作；双击后在 17:15 位置立即出现蓝色 P2 草稿任务卡片，Popover 锚定卡片：![Timed draft card](after/timed-draft-card-popover-light.png) |
| 全天带交互 | 透明 `Button` 单击即打开新建编辑器 | 双击后全天列出现草稿卡片，Popover 预勾选全天并只显示日期：![All-day draft card](after/all-day-draft-card-popover-light.png) |
| 保存后替换 | 只有编辑器，无草稿卡片 | 草稿卡片消失，权威任务卡片 `新任务卡片` 出现在 16:00–17:00：![Saved real card](after/saved-real-card-light.png) |

Before 来自用户提供的当前界面截图（空白 15:00–17:00 区域右侧直接出现新建编辑器）；After 来自本工作树 Debug App，使用 bundled `DemoKshiftClient`，2026-12-22 日视图。所有交互均未写入未保存草稿。

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| 单击空白小时格（16:00） | AX 状态 `calendar-time-block-draft=false`、`task-editor-popover=false`；不创建任务、不弹编辑器。 |
| 双击空白小时格（17:15） | AX 出现 `calendar-time-block-draft-2026-12-22-1035`，值 `新建任务，17:15–18:15，P2`；同一帧出现 TaskEditor Popover，开始/结束为 `2026/12/22 17:15` / `18:15`，全天未勾选。草稿卡片位于双击位置并作为 Popover 锚点。 |
| 在草稿弹窗输入 `新任务卡片` 并保存 | 草稿卡片消失，权威时间块 `新任务卡片`（16:00–17:00，P2）出现在时间轴；快照 revision 从 R8 更新为 R9，右侧计数同步增加。 |
| 草稿弹窗点击「取消」 | `calendar-time-block-draft=false`、`task-editor-popover=false`，草稿卡片与 Popover 同时消失。 |
| 草稿弹窗按 `Escape` | 草稿卡片与 Popover 同时消失，不产生权威任务。 |
| 草稿弹窗打开时点击外部 | Popover 与草稿卡片同时消失，不产生权威任务。 |
| 单击全天带空白 | 无草稿、无 Popover。 |
| 双击全天带空白 | 出现 `calendar-all-day-draft-2026-12-22`（`新建全天任务，新建任务，P2`）草稿卡片；TaskEditor Popover 的「全天」checkbox 已勾选，开始/结束仅显示 `2026/12/22`；Escape 后两者同时清理。 |
| 已有时间块 / 全天任务 | 保留既有的单击选中 + 右侧预览、双击打开详情和显式编辑按钮锚定 quick-edit Popover 行为（由结构与真实 App 回归覆盖）。 |

## AX 审计

全部由真实 Debug App 进程的外部 AX tree 使用 `scripts/audit-macos-accessibility.swift` 捕获：

| 审计 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| 日视图（保存新任务后，空白创建表面存在） | 350 | 73 | PASS — 0 issues / 0 duplicate identifiers |
| 日视图 + 时间草稿卡片 + TaskEditor Popover | 414 | 108 | PASS — 0 issues / 0 duplicate identifiers |
| 日视图 + 全天草稿卡片 + TaskEditor Popover | 412 | 106 | PASS — 0 issues / 0 duplicate identifiers |

审计文件：[day-after-save.json](ax/day-after-save.json)、[timed-draft-popover.json](ax/timed-draft-popover.json)、[all-day-draft-popover.json](ax/all-day-draft-popover.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN make swift-test` | PASS — FFI 5；Core 295（14 skipped）；Adapter 6；Swift Testing 7 |
| `make mac-build` | PASS — `BUILD SUCCEEDED` |
| `make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 705 unique rule IDs |
| `python3 scripts/check_docs.py` | PASS — 270 Markdown / 18 JSON / 267 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 522` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

## 环境说明与未运行项

- 真实 App Before/After 使用 bundled `DemoKshiftClient`（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`）与当前日视图；不依赖 PostgreSQL 或远端服务。真实 PostgreSQL/FFI 联调测试在本次未单独运行；全量 `make swift-test` 中的 live FFI 用例因未配置 `KSHIFT_ENDPOINT` 按预期跳过。
- macOS Debug App 已实际运行并完成单击、双击、保存、取消、Escape、外部关闭、时间草稿卡片、全天草稿卡片与 AX 检查；iOS Simulator Debug build 通过，iOS 真机触控 / VoiceOver / 物理设备 DPI 未人工运行。
- 本 Issue 仅修改共享 SwiftUI 交互、测试、Spec 与证据；不新增 API、schema、Rust、proto 或持久化字段。

## Rebase 后复验（2026-12-23）

PR #523 原分支与 `main` 的 Settings 更新规则发生 `docs/specs/ui.md` 冲突；已将分支 rebase 到 `main@77ae4b65`，保留 `#551` 的 `UI-SET-001` / `QA-UI-031` 与 `#547` 的新事件排期行规则，同时保留本 Issue 的双击创建、草稿卡片与锚定 Popover 规则。

- 复验提交：`51c173da`（`[#522] Require double-click and show draft cards for blank calendar slots`）
- `swift test --filter 'ToolbarCompositionTests|CalendarTimeBlockTests|CalendarTravelTimeTests'`：PASS — 48 tests，0 failures
- `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN swift test`：PASS — FFI 5 / Core 354（17 skipped）/ Adapter 16 / Swift Testing 7
- `KSHIFT_CARGO_OFFLINE=1 make mac-build` / `make ios-build`：PASS — 两个 `BUILD SUCCEEDED`
- `./scripts/check-r0.sh`：PASS — `R0 checks passed`
- `python3 scripts/check_spec_governance.py`：PASS — 8 Active Specs / 741 unique rule IDs
- `python3 scripts/check_docs.py`：PASS — 282 Markdown / 18 JSON / 279 unique slugs
- `python3 scripts/check_capability_catalog.py`：PASS — 78 capabilities / 54 RPCs
- `python3 scripts/check_ui_capability_boundaries.py`：PASS — 2 platforms / 81 mappings / 15 exceptions
- `python3 scripts/check_reverse_coverage.py`：PASS — 78 capabilities / 54 RPCs / 62 FFI symbols
- `./scripts/test-cli-contract.sh`：PASS — `CLI contract checks passed`
- `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 522`：PASS — 0 errors / 0 warnings
- 真实 App（重编后 Debug App + bundled DemoKshiftClient）：单击空白小时格 / 全天带均不出现草稿与 Popover；双击分别在对应位置出现时间草稿卡片 / 全天草稿卡片并打开 TaskEditor Popover；Escape 后两者同步清理。

Rebase 后真实 App 复验报告：[rebased-double-click-verification.json](commands/rebased-double-click-verification.json)，截图：[时间草稿 Popover](after/rebased-timed-draft-popover.png)、[全天草稿 Popover](after/rebased-all-day-draft-popover.png)。
