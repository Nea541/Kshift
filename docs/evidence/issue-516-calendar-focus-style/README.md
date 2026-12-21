---
slug: /evidence/issue-516-calendar-focus-style
title: Issue #516 — 时间块聚焦改为 Apple 日历式填充强调
type: evidence
status: review
updated: "2026-12-21"
owner: "@wyz541"
keywords:
  - Apple Calendar
  - Focus
  - Time Block
  - HIG
description: 记录日历时间块聚焦时移除蓝色系统 focus ring、改用事件状态色填充强调的真实 App、AX 与测试证据。
---

# Issue #516 — 时间块聚焦改为 Apple 日历式填充强调

## 结论

PASS（实现、真实 App、AX、全量 Swift tests、macOS / iOS Debug build 与静态门禁已通过；等待 PR 合并和 UX 终态验收）。

时间块键盘聚焦时不再出现粗蓝色系统 focus ring。聚焦 / 选中态改为 Apple 日历式的状态色填充增强，保留既有左侧 3px 状态条，外描边不随聚焦变化。

## 根因与修正

- 根因：`PlannerCalendarTimeBlock` 使用 `.focusable()` 但未关闭系统 focus effect，Tab 聚焦时 macOS 在事件块外绘制粗蓝色 focus ring，与 Apple Calendar 的选中交互不一致。
- 修正：
  - 时间块增加 `@FocusState private var isFocused`，并使用 `.focused($isFocused)` + `.focusEffectDisabled()`。
  - 用局部 `isSelectedOrFocused` 驱动 `fillOpacity`：Light 下非 todo 状态色从 `0.11` 增强到 `0.24`，Dark 下从 `0.19` 增强到 `0.32`；todo 与 Reduce Transparency 分支同步增强。
  - 指针悬停仅做较轻的填充强调，不触发焦点环。
  - 外描边在常规对比度下固定为 `0.75pt / 26%` 状态色，不随 focus / selected / hover 加深；Increased Contrast 继续使用 `1.5pt` primary 描边。
  - 移除本地易残留的 `@State isSelected`，选中态统一来自父级 `selectedSegmentID`；补充 `.accessibilityAddTraits(isSelected ? .isSelected : [])`。
  - 更新 `docs/specs/ui.md` 的 `UI-CAL-014`、`QA-UI-030` 与 `ToolbarCompositionTests` 结构回归测试。

## 原生参考

真实 macOS Apple 日历中，事件选中后使用事件色填充强调，不出现蓝色外框；Kshift 现在采用同样的「填充变化、无 focus ring」语义，同时保留状态色与左侧状态条，避免用边框表达聚焦。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 用户反馈的聚焦边框 | ![User blue focus ring](before/user-blue-focus-ring.png) | ![Focused Done item native fill](after/done-item-focused-native-fill.png) |
| 真实 App 键盘聚焦 `Done item` | ![Reproduced blue focus ring](before/repro-done-item-focus-ring.png) | ![Unfocused baseline](after/three-day-unfocused-main.png) |
| 关闭 Popover 后恢复焦点 / 选中 | 焦点环出现 | ![Selected without focus ring](after/done-item-selected-after-popover.png) |
| 暗色模式键盘聚焦 | 原实现会显示蓝色外框 | ![Dark focused fill](after/done-item-focused-dark.png) |
| Accessibility 3 键盘聚焦 | 原实现会显示蓝色外框 | ![AX3 focused fill](after/done-item-focused-ax3.png) |

After 截图来自真实 PostgreSQL + FFI Debug App、`KSHIFT_NOW=2026-12-19T02:00:00Z`（Asia/Shanghai 10:00）、项目 `Calendar Time Blocks` Revision 12，由 `screencapture -l` 捕获 Kshift 窗口组。聚焦后的 `Done item` 填充由浅绿增强为更明确的状态绿，无蓝色边框、无外扩描边。

## 真实 App 走查

| 操作 | 实际结果 |
| --- | --- |
| 三日视图 · Tab 聚焦 `Done item` | 无蓝色 focus ring；`Done item` 绿色填充明显增强，左侧状态条与外描边保持不变。 |
| 聚焦后按 Return | 打开 `Done item` 的 anchored 编辑 Popover。 |
| 按 Escape 关闭 Popover | 键盘焦点回到 `Done item`；辅助功能暴露 `selected`，仍无蓝色 focus ring。 |
| 未聚焦基线对比 | 常规态为浅色填充，聚焦 / 选中态填充更深，两者通过填充而非外框区分。 |
| Dark / Accessibility 3 | 聚焦填充与文本保持清晰，无裁切、无蓝色 focus ring、无重复 identifier。 |

## AX 与真实渲染审计

| 审计 | 元素数 | 结果 |
| --- | ---: | --- |
| Light · 键盘聚焦 Done item | 315 | PASS — 0 issues / 0 duplicate identifiers |
| Light · 聚焦后 Return Popover | 406 | PASS — 0 issues / 0 duplicate identifiers |
| Accessibility 3 · 键盘聚焦 Done item | 321 | PASS — 0 issues / 0 duplicate identifiers |

Audit 文件：[focused-done-item.json](ax/focused-done-item.json)、[focused-done-item-popover.json](ax/focused-done-item-popover.json)、[focused-done-item-ax3.json](ax/focused-done-item-ax3.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT ... KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 289 passed / 13 skipped / 0 failed；Adapter 6；Swift Testing 7 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 705 unique rule IDs |
| `python3 scripts/check_docs.py` | PASS — 267 Markdown / 18 JSON / 264 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 516` | PASS — 0 errors / 0 warnings |
| 真实 App AX audit | PASS — 315 / 406 / 321 元素，全部 0 issues / 0 duplicate identifiers |

## 环境说明与未运行项

- 真实 App 使用现有验收 scratch `/Users/wyz/workspace/scratch/kshift-timeblock-acceptance-20261219-191903-46581` 与本地 `kshift-server`（`https://localhost:57810`），未写入新的测试数据。
- Increased Contrast 未手动切换系统设置验证；`contrast == .increased` 的 `1.5pt` primary 描边分支保持不变并参与编译，Light / Dark / Accessibility 3 已人工走查。
- iOS 真机触控、VoiceOver 与物理设备 DPI 未人工运行；iOS Simulator Debug build 通过。
- Worktree 与 branch 暂保留，等待 PR 合并及 `@wyz541` UX 终态验收后再按 #516 清理批准流程处理。
