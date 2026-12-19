---
slug: /evidence/issue-487-visible-timeblock-views
title: Issue #487 — 恢复 iPhone 时间块可见五视图切换
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - iPhone
  - Time Block
  - Navigation
  - Apple HIG
  - Playwright
description: 记录恢复 iPhone 个人时间块“日 / 三日 / 周 / 月 / 列表”常驻可见视图切换的 Before/After、交互契约与 Playwright 回归结果。
---

# Issue #487 — 恢复 iPhone 时间块可见五视图切换

## 结论

PASS（本地 Playwright 回归、HTML/JS 语法检查与仓库静态检查完成，等待 PR 合并并由 GitHub Pages 发布）。iPhone 个人时间块主栏下恢复常驻可见的五段视图切换 `日 / 三日 / 周 / 月 / 列表`；底部仍只保留 `日程 / 统计 / 四象限 / 搜索` 四个顶层 Tab，右上菜单收敛为时间范围导航，不再包含重复的视图粒度。

## 根因

Issue #483 把 `日 / 三日 / 周 / 月 / 列表` 全部移入右上角滑杆菜单，菜单默认隐藏，导致用户首屏无法看到时间块视图，形成“视图没有了”的回归。本次修复保留 #483 的单一顶层导航原则，但把时间块粒度重新提升为首屏可见的独立分段控件，并删除右上菜单里的重复粒度入口。

## 交互与布局调整

- 主栏下新增唯一可见的 `日 / 三日 / 周 / 月 / 列表` 五段视图控件，使用系统选中滑块和 44pt 触控热区。
- 右上圆钮改用日历与左右箭头图标，菜单只保留 `上一个 / 今天 / 下一个` 时间范围控制。
- 底部保持四 Tab：`日程 / 统计 / 四象限 / 搜索`；不再增加重复的 `列表` 顶层 Tab。
- 搜索打开时隐藏日程专属视图分段，关闭搜索后恢复，避免悬浮搜索面板切出半截控件。
- 五段视图控件支持 `←` / `→` 键盘切换；URL `granularity` 深链与切换后的选中态保持同步。
- macOS 原有顶部五视图分段保持可见，不显示 iPhone 专用视图分段。

## Before / After

| 场景 | Before：视图只藏在未展开的右上菜单 | After：首屏可见并有明确选中态 |
| --- | --- | --- |
| 日视图 | ![Before day without visible view switch](before/iphone-day-no-view-switch.png) | ![After day with visible view switch](after/iphone-day-view-tabs.png) |
| 周视图 | ![Before week without visible view switch](before/iphone-week-no-view-switch.png) | ![After week with visible view switch](after/iphone-week-view-tabs.png) |

After 五视图与暗色模式实拍：

| 日 | 三日 | 周 |
| --- | --- | --- |
| ![After day](after/iphone-day-view-tabs.png) | ![After three day](after/iphone-three-day-view-tabs.png) | ![After week](after/iphone-week-view-tabs.png) |

| 月 | 列表 | 暗色月视图 |
| --- | --- | --- |
| ![After month](after/iphone-month-view-tabs.png) | ![After list](after/iphone-list-view-tabs.png) | ![After dark month](after/iphone-month-view-tabs-dark.png) |

## Playwright 回归结果

完整机器可读结果：[playwright-results.json](playwright-results.json)。本次共执行 35 项断言，全部通过。

| 检查 | 实际结果 |
| --- | --- |
| iPhone 首屏视图切换 | PASS — `[data-personal-ios-view-tabs]` 可见，按顺序为 `日 / 三日 / 周 / 月 / 列表` |
| 视图热区与对齐 | PASS — 五个按钮宽约 `71.4px`、高 `44px`，全部位于 `402×874` frame 内且不裁切 |
| 单一视图入口 | PASS — 首屏只有五段视图控件；右上菜单中 `[data-personal-granularity]` 数量为 0 |
| 底部导航 | PASS — 仅 `日程 / 统计 / 四象限 / 搜索` 四项；没有重复的 `列表` Tab |
| 五视图切换 | PASS — 日 / 三日 / 周分别渲染 `1 / 3 / 7` 日时间轴，月渲染月历，列表渲染按日期分组列表 |
| 顶层选中态 | PASS — 切换任意时间块视图后 `日程` 仍为唯一选中 Tab |
| 键盘导航 | PASS — 五段视图控件支持 `←` / `→` 切换并同步焦点与选中态 |
| 右上时间范围菜单 | PASS — 只含 `‹ / 今天 / ›`；`Esc` 可关闭；日历与箭头图标、`aria-label="打开时间范围菜单"` |
| 搜索交互 | PASS — 搜索打开时隐藏视图分段并选中搜索 Tab；关闭后恢复视图分段 |
| URL 深链 | PASS — `granularity=day / threeDay / week / month / list` 均恢复对应选中态与内容（逐一验证） |
| 暗色模式 | PASS — 选中段有独立高亮表面与高对比文字，`402×874` 无溢出 |
| macOS 回归 | PASS — 桌面原有五视图分段仍可见且 `week` 保持选中；iPhone 专用分段隐藏 |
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
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 487` | PASS — 0 errors / 0 warnings |
| `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 19 --strict --format json` | PASS — `taskWorktreeCountMatches=true`；19 个 task worktrees；#487 当前 worktree 识别为 active |

Capability catalog snapshot：`ab4446881b98c4e5713e80cfaffdd56c70e14ccb4874ed59394bef1bcdbb9bee`。

## 证据边界

- 本证据只覆盖 `docs/design/kshift-interaction-demo.html` 静态交互 Demo 的本地 Chrome Playwright 回归与截图，不代表生产 SwiftUI / UIKit / AppKit 已修改或已发布。
- Before 截图来自合并基线 `main@5c5738d6` 的公开 Demo；After 截图来自 Issue #487 worktree。
- PR CI、GitHub Pages 部署和用户视觉验收在合并后执行；本文件不提前记录尚未运行的结果。
