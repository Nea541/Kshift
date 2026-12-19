---
slug: /evidence/issue-483-iphone-single-nav
title: Issue #483 — 修复 iPhone 个人时间块重复导航
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - iPhone
  - Navigation
  - TickTick
  - Apple HIG
  - Regression
description: 记录 iPhone 个人时间块底部导航与右上角视图菜单重复的问题、单一视图导航重构方案、Before/After 截图与 Playwright 回归结果。
---

# Issue #483 — 修复 iPhone 个人时间块重复导航

## 结论

PASS（本地 Playwright 回归与静态检查完成，等待合并部署）。iPhone 个人计划底部导航只保留顶层页面 `日程 / 统计 / 四象限 / 搜索`；`日 / 三日 / 周 / 月 / 列表` 全部收口到右上角单一“时间块视图与时间范围”菜单。左上下文菜单不再重复 `统计` 入口。

## 根因

1. 底部 `.personal-mobile-tabs` 同时放置了 `时间块 / 列表 / 统计 / 四象限 / 搜索`，把 `时间块` 和 `列表` 当成两个顶层 Tab。
2. 右上角 `.personal-ios-view-menu` 又提供 `日 / 三日 / 周 / 月 / 列表`，`列表` 被两套导航同时表达。
3. 点击底部 `时间块` Tab 时 `personal-open-timeline` 会把列表中保留的粒度强制改回上一个时间轴粒度。
4. 左上下拉菜单再次提供 `统计` 页面入口，与底部 `统计` Tab 重复。

## Before / After

| 场景 | Before：重复导航（5 个底部 Tab） | After：单一视图导航（4 个顶层 Tab） |
| --- | --- | --- |
| iPhone 周视图 | ![Before week 5 tabs](before/iphone-week-5tabs.png) | ![After week 4 tabs](after/iphone-week-4tabs.png) |
| 右上角视图菜单 | ![Before duplicate view menu](before/iphone-view-menu-duplicate.png) | ![After single view menu](after/iphone-view-menu-single-nav.png) |
| iPhone 列表视图 | ![Before list bottom tab](before/iphone-list-bottom-tab.png) | ![After list with schedule selected](after/iphone-list-schedule-selected.png) |

After 中列表由右上角视图菜单进入，底部 `日程` 保持选中；列表与时间轴都属于同一个个人日程页面。

## 实现摘要

- `docs/design/kshift-interaction-demo.html`
  - 底部 `.personal-mobile-tabs` 从 5 项收敛为 `日程 / 统计 / 四象限 / 搜索` 4 项，移除重复 `列表` Tab。
  - `data-personal-dock-tab="timeline"` 改为语义化的 `schedule`，标签由 `时间块` 改为 `日程`，`aria-label="个人日程"`。
  - 底部 `日程` Tab 在 `日 / 三日 / 周 / 月 / 列表` 全部视图及详情页中保持选中；点击它不再重置当前粒度。
  - `syncPersonalPage` 删除 `timeline` / `list` 双 Tab 判定，改为 `schedule` + `stats` + `search` 三个顶层页面状态；搜索打开时仅 `搜索` Tab 选中。
  - `personal-open-schedule` 关闭搜索与弹出菜单、进入 `schedule` 页面但保留当前时间块粒度。
  - 左上 `.personal-ios-more-menu` 移除重复 `统计` 页面入口，保留项目、业务对象、筛选、刷新、今天。
  - 桌面端和 iPhone 四象限的 `日 / 三日 / 周 / 月 / 列表` 与需求视图逻辑不变。
- `docs/design/interaction-demo.md`
  - 更新 iPhone 底部四 Tab、单一视图导航、验收步骤与布局约束。
- `docs/evidence/issue-479-demo-calendar-quadrant/mobile-layout-research.md`
  - 更新 TickTick 调研映射：底部 Tab 负责顶层页面，时间轴 / 月历 / 列表由右上角视图菜单切换。
- `docs/evidence/issue-479-demo-calendar-quadrant/README.md`
  - 保留历史截图，并注明 Issue #483 已修正导航层级。

## Playwright 回归结果

| 检查 | 实际结果 |
| --- | --- |
| iPhone 预览尺寸 | PASS — CSS 逻辑屏幕 `402×874px`，设备框 `416×888px` |
| 底部顶层导航 | PASS — 4 个 Tab：`日程 / 统计 / 四象限 / 搜索`；`list` Tab 不存在；底部 `data-personal-granularity` 数量为 0 |
| 视图切换唯一入口 | PASS — 可见的 5 个 `日 / 三日 / 周 / 月 / 列表` 粒度按钮全部位于 `[data-personal-ios-view]` 菜单内 |
| 列表视图 | PASS — 顶部菜单选择 `列表` 后 `.personal-list` 可见；底部 `日程` 仍 `aria-selected=true` |
| 点击日程不重置粒度 | PASS — 列表视图中点击底部 `日程` 后仍为 `list`，列表持续可见 |
| 列表行 → 详情 → 日程 | PASS — 进入详情时 `日程` 保持选中；点击 `日程` 返回列表且粒度仍为 `list` |
| 统计 / 搜索 | PASS — 底部 `统计` 选中时 `日程` 取消选中；搜索打开时仅 `搜索` 选中，点击 `日程` 关闭搜索并回到列表 |
| 上下文菜单 | PASS — `[data-personal-ios-more]` 无 `[data-personal-page-tab="stats"]`；保留项目、3 个业务对象、刷新、今天 |
| 键盘导航 | PASS — 底部四 Tab 支持 `←` / `→` 循环，切换后不改变当前时间块粒度 |
| 其他视图回归 | PASS — iPhone 月视图下 `日程` 选中；底部 `四象限` 可进入需求四象限；桌面 macOS 的 `列表` 粒度切换正常 |
| 390px 窄屏 | PASS — `documentElement.scrollWidth = body.scrollWidth = 390 = innerWidth` |
| 页面运行错误 | PASS — 无 `pageerror`、无控制台错误（favicon 路由隔离） |

## 执行检查

| 检查 | 实际结果 |
| --- | --- |
| HTMLParser | PASS — HTML 可解析 |
| 内联脚本 `node --check` | PASS |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `git diff --check` | PASS |
| Issue 关系审计（#483） | PASS — 0 errors / 0 warnings |
| Worktree 审计 | PASS — 当前 worktree clean、0 unpushed、remote branch present |

## 证据边界

- 本证据只验证 HTML Demo 的 iPhone 个人计划导航层级与本地/窄屏回归，不代表生产 SwiftUI / UIKit 实现。
- 不修改生产数据模型、同步合同、权限、埋点或真机行为。
