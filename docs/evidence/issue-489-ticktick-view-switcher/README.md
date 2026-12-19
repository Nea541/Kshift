---
slug: /evidence/issue-489-ticktick-view-switcher
title: Issue #489 — 对齐 TickTick：回收 iPhone 时间块视图入口
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - iPhone
  - TickTick
  - Time Block
  - Navigation
  - Apple HIG
  - Playwright
description: 记录撤掉常驻五段视图长条、改用右上角当前视图胶囊与单一 anchored menu 的 Before/After、交互取舍与 Playwright 回归结果。
---

# Issue #489 — 对齐 TickTick：回收 iPhone 时间块视图入口

## 结论

PASS（本地 Playwright 回归、HTML/JS 语法检查与仓库静态检查完成，等待 PR 合并并由 GitHub Pages 发布）。iPhone 个人时间块首屏不再插入常驻五段视图长条；顶栏右侧改为显示当前视图的紧凑胶囊（如 `周 ⌄`），点击后打开唯一 anchored menu，集中提供时间范围与 `日 / 三日 / 周 / 月 / 列表`。日期条直接贴在单行顶栏下，底部仍只保留 `日程 / 统计 / 四象限 / 搜索` 四个顶层 Tab。

## 迭代依据

- Issue #487 用常驻五段 segmented control 解决了视图不可发现的问题，但对照 TickTick iOS 8.3.10 官方 App Store 截图与 TickTick Help Center（Week View / Month View / List View / Calendar View Options），TickTick 的 iPhone 日历不在标题栏下增加一整行五段长条；它保持单行顶栏、紧凑视图切换入口、日期条直接接在下方。
- 本次不回到 #483 的纯图标隐藏菜单，也不保留 #487 的占高长条：右上角入口直接显示当前视图短标签（`日 / 三日 / 周 / 月 / 列表`）与展开指示，点击后菜单同时包含时间范围和五个视图选项。这样既保持 TickTick 的紧凑层级，也保留清晰的视图可发现性。

## Before / After

| 场景 | Before：Issue #487 的常驻五段长条 | After：单行顶栏 + 当前视图胶囊 |
| --- | --- | --- |
| 收起态 | ![Before persistent five-segment row](before/iphone-week-five-segment-row.png) | ![After compact week view trigger](after/iphone-week-trigger-closed.png) |
| 展开态 | 菜单只含时间范围，视图在第二行常驻 | ![After single view and range menu](after/iphone-week-view-menu.png) |

切换五个视图后，顶栏当前视图胶囊同步回显：

| 日 | 三日 | 周 |
| --- | --- | --- |
| ![After day trigger](after/iphone-day-trigger-closed.png) | ![After three-day trigger](after/iphone-three-day-trigger-closed.png) | ![After week trigger](after/iphone-week-trigger-closed.png) |

| 月 | 列表 | 暗色月视图菜单 |
| --- | --- | --- |
| ![After month trigger](after/iphone-month-trigger-closed.png) | ![After list trigger](after/iphone-list-trigger-closed.png) | ![After dark month menu](after/iphone-month-view-menu-dark.png) |

## Playwright 回归结果

完整机器可读结果：[playwright-results.json](playwright-results.json)。本次共执行 32 项断言，全部通过。

| 检查 | 实际结果 |
| --- | --- |
| 首屏结构 | PASS — `[data-personal-ios-view-tabs]` 不存在；菜单收起时可见 `[data-personal-granularity]` 数量为 0，没有第二行视图长条 |
| 顶栏右侧当前视图入口 | PASS — 周视图显示 `周`，`aria-label="切换时间块视图，当前周"`，按钮 `68×44px`，位于 `402×874` frame 内 |
| 顶栏对齐 | PASS — 左右列固定为 `72px / 1fr / 72px`，月份标题中心与 frame 中心偏差 `0.5px` |
| 日期条位置 | PASS — 日期条顶部与顶栏底部仅相隔 `2px`，没有中间视图行 |
| 底部导航 | PASS — 仍为 `日程 / 统计 / 四象限 / 搜索` 四项，无重复 `列表` Tab |
| 单一 anchored menu | PASS — 菜单尺寸约 `252×351.9px`，完全位于 frame 内；`aria-label="时间块视图与时间范围"` |
| 菜单内容 | PASS — 时间范围为 `‹ / 今天 / ›`；五项视图顺序为 `日 / 三日 / 周 / 月 / 列表`，当前周项 `aria-checked=true` 且有唯一对勾 |
| 初始焦点 | PASS — 打开菜单后焦点落到当前选中的 `周` 菜单项 |
| 五视图切换 | PASS — 逐项切换后，入口短标签、`aria-label`、视图内容、period 文案和底部 `日程` 选中态全部同步；菜单自动关闭 |
| 时间范围导航 | PASS — 在同一菜单点击 `下一个` 后，范围标题由 `12 月 13 日` 更新为 `12 月 14 日`，当前视图仍为 `日` |
| 菜单关闭 | PASS — `Esc` 关闭菜单并将 `aria-expanded` 恢复为 `false` |
| 搜索 | PASS — 搜索面板位于顶栏下，当前视图入口保持可见，底部选中态切到 `搜索`，无第二行视图条 |
| URL 深链 | PASS — `granularity=day / threeDay / week / month / list` 分别恢复对应入口短标签和内容 |
| 暗色模式 | PASS — 月视图入口显示 `月`；菜单选中项与未选中项表面色、文字色均不同，选中项为系统蓝语义；无溢出 |
| macOS 回归 | PASS — 桌面原有 `.personal-granularity` 五视图按钮仍可见且 `week` 选中；iPhone 专用入口隐藏，无不存在的常驻行 |
| 390px 窄屏 | PASS — 文档 `scrollWidth=390`，无文档级横向溢出 |
| 运行时错误 | PASS — 0 个 `pageerror`，0 个 `console.error` |

## 静态与治理检查

| 检查 | 实际结果 |
| --- | --- |
| Python `HTMLParser` | PASS |
| 抽取内联脚本后 `node --check` | PASS |
| `git diff --check` | PASS |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `./scripts/check-platform-boundaries.sh` | PASS — `Platform boundary check passed` |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 15 command variants |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 489` | PASS — 0 errors / 0 warnings |
| `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 20 --strict --format json` | PASS — `taskWorktreeCountMatches=true`；20 个 task worktrees；#489 当前 worktree 识别为 active |

Capability catalog snapshot：`ab4446881b98c4e5713e80cfaffdd56c70e14ccb4874ed59394bef1bcdbb9bee`。

## 证据边界

- 本证据只覆盖 `docs/design/kshift-interaction-demo.html` 静态 HTML Demo 的本地 Chrome Playwright 回归与截图，不代表生产 SwiftUI / UIKit / AppKit 已修改或已发布。
- Before 截图来自 Issue #487 部署基线 `main@ecd8560e`；After 截图来自 Issue #489 worktree。
- TickTick 官方材料只作为公开信息架构依据，不复制其品牌资产或截图到仓库；Issue #479 的调研记录仍保留为历史依据。
- PR CI、GitHub Pages 部署和用户视觉验收在合并后执行；本文件不提前记录尚未运行的结果。
