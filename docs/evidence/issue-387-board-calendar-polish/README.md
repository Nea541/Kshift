---
slug: /evidence/issue-387-board-calendar-polish
title: Issue 387 macOS Board and Calendar polish evidence
type: report
status: active
updated: "2026-12-13"
keywords:
  - Board
  - Calendar
  - Work List
  - Delivery Pipeline
  - macOS
  - visual acceptance
  - Issue 387
description: 记录 macOS 看板状态列、六周月历、任务交互和无障碍审计的真实 App 验收证据。
---

# Issue 387 macOS Board and Calendar polish evidence

## 用户问题

人员排期和工作列表已达到可接受水平后，看板与日历仍需继续迭代：

- 看板只显示选中自然日并按负责人分栏，不能作为跨日期状态看板使用。
- 日历只有日期数量徽标和下方重复列表，没有 Demo 中逐日事件 Chip 的月份网格。
- 工作列表点击 Discussion / Issue / PR 时，详情必须默认进入该事项的 Kshift 统一交付工单流水线，而不是普通摘要。

## 实现结果

- 看板消费全部 `filteredTasks`，固定为 `待处理 / 进行中 / 受阻 / 已完成` 四列。
- 常规窗口四列等宽铺满；1180×800 下仍保持四列可读。
- 卡片显示标题、优先级、标签、负责人、计划日期和逾期状态。
- 卡片本身是原生可访问 `Button`，点击打开任务详情；卡片菜单可移动到其他状态。
- 卡片保留 `.draggable(task.id)`，状态列保留 `.dropDestination` 并调用既有 `setStatus` command。
- 月历改为 7 列 × 6 行月份网格，直接显示逐日事件 Chip 和 `+N` 溢出计数。
- 多日任务按计划起止自然日在覆盖的每一天显示；事件 Chip 点击打开任务详情。
- 日历月份切换和“今天”统一放在 macOS Workspace 单行工具栏，内容区不再重复月份工具栏。
- 顶部左右动作组分别合并进单一原生 Liquid Glass 胶囊：日历导航与“今天”共用左侧胶囊，筛选/刷新/新建共用右侧胶囊；内部以细分隔线表达动作边界，仅新建保持 accent segment。
- 日历事件保留拖拽和日期格 `dropDestination`，调用既有 `moveTask` command。
- `docs/specs/ui.md` 增加 `UI-BRD-001` 至 `UI-BRD-003`、`UI-CAL-001` 至 `UI-CAL-004`，以及 `UI-GLS-009`。

## Work List 流水线详情

该入口由 #350 / PR #351 交付，本分支消费其既有结果并负责最终验收：

- `WorkItemPeek` 默认模式为 `交付链路`。
- `事项详情` 保留为次级切换。
- 独立详情窗口展示宏阶段、详细验证节点、当前节点、Blocker、Next condition、规则矩阵和 source freshness。
- #350 的真实 macOS 流水线截图：`docs/evidence/issue-350-worklist-discussion-first/after-detail-dialog.png`。
- 本 Issue 不重复修改 Discussion-first Work List 语义，避免覆盖已认可布局。

## Before / After

| Before Board | Before Calendar |
| --- | --- |
| ![Before Board](before-board.png) | ![Before Calendar](before-calendar.png) |

| After Board — Light 1440×1000 | After Calendar — Light 1440×1000 |
| --- | --- |
| ![After Board Light](after-board-light-1440x1000.png) | ![After Calendar Light](after-calendar-light-1440x1000.png) |

| After Board — Dark 1440×1000 | After Calendar — Dark 1440×1000 |
| --- | --- |
| ![After Board Dark](after-board-dark-1440x1000.png) | ![After Calendar Dark](after-calendar-dark-1440x1000.png) |

| Narrow Board — Dark 1180×800 | Narrow Calendar — Dark 1180×800 |
| --- | --- |
| ![Narrow Board](after-board-dark-1180x800.png) | ![Narrow Calendar](after-calendar-dark-1180x800.png) |

| Board Card Detail | Status Move Result |
| --- | --- |
| ![Board card detail](board-card-detail-dark-1180x800.png) | ![Board status move](board-status-move-dark-1180x800.png) |

## 实际运行结果

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| macOS Debug build | PASS | `macos-build.txt` — `BUILD SUCCEEDED` |
| Full Swift test suite | PASS — 155 XCTest + 6 adapter tests；7 skipped | `swift-tests.txt` |
| Board/Calendar layout tests | PASS — 4/4 | `swift-tests.txt` |
| Board AX audit | PASS — 0 issues | `board-accessibility-audit.json` |
| Calendar AX audit | PASS — 0 issues | `calendar-accessibility-audit.json` |
| Calendar next / previous month | PASS | `interaction-results.json` |
| Calendar event opens task detail | PASS | `interaction-results.json` |
| Board card opens task detail | PASS | `interaction-results.json` |
| Board status move | PASS — revision 8→9 | `interaction-results.json` |
| R0 governance / capability / UI boundary | PASS | `r0.txt` |
| CLI contract | PASS | `cli-contract.txt` |
| Issue relation audit | PASS — 0 errors, 0 warnings | #387 |

## 未运行

- 直接指针拖拽没有由 Computer Use drag primitive 成功发起 SwiftUI drag session；未把它记录为通过。状态移动 command 已实际验证，`draggable`/`dropDestination` 代码路径保留。
- 本轮没有重新执行真实 GitHub 对账；视觉证据使用 bundled `DemoKshiftClient`，只声明布局和交互，不声明 GitHub freshness。
- iOS 本轮不在范围内，未运行 iOS 视觉验收。

## 证据边界

- 所有 After 截图来自真实 macOS Debug App，不是 HTML Demo 截图。
- Demo 只提供布局和信息层级参考。
- 浅色、深色、常规和窄窗口均来自真实 SwiftUI 渲染。
- AX 审计读取运行中 App 的 external accessibility tree；系统滚动条按钮被明确列为 native-scroll-chrome exemption。

## Integrity

```bash
(cd docs/evidence/issue-387-board-calendar-polish && shasum -a 256 -c SHA256SUMS)
```
