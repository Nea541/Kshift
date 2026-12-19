---
slug: /evidence/issue-485-remove-table-view
title: Issue #485 — 删除 HTML Demo 需求工单表格视图
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - iPhone
  - Navigation
  - Table View
  - Playwright
  - Regression
description: 记录删除 HTML 交互 Demo 中需求工单表格视图的 Before/After、旧链接回退、Apple HIG 导航收敛与 Playwright 回归结果。
---

# Issue #485 — 删除 HTML Demo 需求工单表格视图

## 结论

PASS（本地 Playwright 回归、HTML/JS 语法检查与仓库静态检查完成，等待 PR 合并并由 GitHub Pages 发布）。需求工单只保留 `列表 / 看板 / 日历 / 四象限` 四个视图；全局场景条、桌面端形态切换和 iPhone 四象限底部导航中的 `表格` 入口均已删除。旧 `mode=table` / `view=table` 链接安全回退到需求工单列表。

## 变更范围

- `docs/design/kshift-interaction-demo.html`
  - 删除全局场景条 `需求工单 · 表格`。
  - 从 `businessObjects.issues.modes` 删除 `table` 形态，桌面端顶部形态切换只保留四视图。
  - 删除 `viewMeta.table`、`viewBusinessObject.table`、`data-view-panel="table"`、`data-table-body` 与 `renderTable` 渲染路径。
  - 删除 iPhone `mobileViewIcons.table`，底部需求工单视图导航改为 `列表 / 看板 / 日历 / 四象限`。
  - 删除仅服务表格页的 `.table-shell` / `.data-table` 样式及 Windows 覆盖。
  - 为 `?mode=table` 与 `?view=table` 增加兼容回退：忽略已删除形态并进入 `workList`，不出现空白页或脚本错误。
- `docs/design/interaction-demo.md`
  - 同步把需求工单形态与验收范围收敛为四视图。
  - 同步更新 `mode` URL 参数表。

## Before / After

| 场景 | Before：5 个需求工单视图 | After：4 个需求工单视图 |
| --- | --- | --- |
| iPhone 四象限底部导航 | ![Before iPhone quadrant with 5 tabs](before/iphone-quadrant-5views.png) | ![After iPhone quadrant with 4 tabs](after/iphone-quadrant-4views.png) |
| macOS 需求工单顶部形态切换 | ![Before macOS issues with table mode](before/macos-issues-5views.png) | ![After macOS issues without table mode](after/macos-issues-4views.png) |

Before 中的 `表格` 位于 iPhone 底部导航最右侧（第 5 项）和 macOS 顶部形态切换第 4 项；After 中两处均不再出现。

## Playwright 回归结果

完整机器可读结果：[playwright-results.json](playwright-results.json)。本次共执行 35 项断言，全部通过。

| 检查 | 实际结果 |
| --- | --- |
| macOS 需求工单模式 | PASS — 顶层形态顺序为 `workList / board / calendar / quadrant`，标签为 `列表 / 看板 / 日历 / 四象限` |
| 表格 DOM 清理 | PASS — `[data-scenario="table"]`、`[data-view-panel="table"]`、`[data-table-body]`、`[data-view="table"]` 和文本为 `表格` 的导航按钮数量均为 0 |
| 四视图切换 | PASS — 逐一点击列表 / 看板 / 日历 / 四象限，对应 panel 可见、Tab 选中态同步 |
| 四视图打开任务 | PASS — 列表、看板、日历、四象限均打开现有任务编辑器，关闭后状态恢复 |
| 旧 URL 回退 | PASS — `?object=issues&mode=table`、`?object=issues&view=table` 与无 object 的 `?mode=table` 均进入 `workList` |
| iPhone 四象限底部导航 | PASS — `.quadrant-mobile-dock` 仅 4 项：`列表 / 看板 / 日历 / 四象限`，不含 `表格` |
| iPhone 402×874 预览 | PASS — `device-frame` 内容视口 `402×874`；frame、shell、dock 均无横向或纵向内容溢出 |
| iPhone 触控热区 | PASS — 四个底部视图按钮宽度约 `73.4px`、高度 `48px`，全部满足至少 `44pt` 且无裁切 |
| iPhone 视图入口回归 | PASS — 从四象限底部点击列表可进入需求工单列表；列表页顶部视图仍只有四项 |
| iPhone 四视图直达 | PASS — `mode=workList` / `board` / `calendar` / `quadrant` 均可直达对应视图并渲染任务 |
| 390px 窄屏 | PASS — 文档 `scrollWidth=390`，无文档级横向溢出，四象限底部仍为四视图 |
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
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 485` | PASS — 0 errors / 0 warnings |
| `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 18 --strict --format json` | PASS — 18 个 task worktree，`taskWorktreeCountMatches=true`；#485 当前 worktree 识别为 active |

Capability catalog snapshot：`ab4446881b98c4e5713e80cfaffdd56c70e14ccb4874ed59394bef1bcdbb9bee`。

## 保留范围

本 Issue 只删除需求工单的表格视图，没有改动以下矩阵或其他 `<table>` 语义组件：

- 个人时间块的“活动类型 × 紧急度”矩阵。
- 人员排期负荷矩阵。
- 统一工单流水线的字段矩阵。

也没有修改 Swift、Rust、Proto、FFI、服务端或生产合同。

## 证据边界

- 本证据只覆盖 `docs/design/kshift-interaction-demo.html` 静态交互 Demo 的本地 Chrome Playwright 回归与视觉截图，不代表生产 App 已修改或已发布。
- PR CI 与 GitHub Pages 部署需要在 PR 创建和合并后执行；本文件不提前记录尚未运行的结果。
- Before 截图来自合并基线 `main@84c5b464`；After 截图来自 Issue #485 worktree 的同一 Demo 与固定视口。
