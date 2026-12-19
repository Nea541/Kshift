---
slug: /evidence/issue-479-demo-calendar-quadrant
title: Issue #479 — HTML Demo 日历多视图、时间块与四象限 Review
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - Calendar
  - Time Block
  - Quadrant
  - Apple HIG
  - macOS
  - iPhone
description: 记录 Issue #479 在 HTML 交互 Demo 中落地日、三日、周、月、列表时间块与四象限任务 Review 的 Before/After 视觉与交互证据。
---

# Issue #479 — HTML Demo 日历多视图、时间块与四象限 Review

## 结论

PASS（本地静态 Demo 的交互与视觉自检完成，等待用户验收）。本次只迭代 HTML 交互 Demo 与说明文档，不修改 Swift、Rust、生产数据模型或同步合同。

- 个人时间块新增 `日 / 三日 / 周 / 月 / 列表` 五种粒度。
- 日、三日、周显示 06:00–24:00 小时轴、当前时间线、可点击空白小时和可拖拽时间块。
- 拖拽支持跨日期改期，并在重叠或超出 24:00 时阻止并给出错误提示。
- 月视图按月历展示每日时间块；列表视图按自然日期分组，采用 grouped rows 与内缩分割线，并禁用不适用于“全部时间块”的时间范围导航。
- 选择时间块后，详情面板与当前日期范围保持一致；切换粒度时优先保留仍然可见的选中项。
- 需求工单新增四象限 Review：按重要性（P0/P1）与紧急性（已逾期或 3 天内到期）分组，已完成任务不进入矩阵。
- 四象限卡片保留优先级、状态、负责人和日期，点击可打开现有任务编辑器进入 Review / 编辑。

## Before / After

Before 截取自 `origin/main@46abf6ef`；After 截取自 Issue #479 工作树本地静态服务。

| Before：仅日 / 周 / 月，详情与日期脱节 | After：日 / 三日 / 周 / 月 / 列表与同步详情 |
| --- | --- |
| ![Before personal day](before/personal-day-macos.png) | ![After personal day](after/personal-day-light.png) |

| Before：需求工单无四象限入口 | After：四象限 Review 全貌 |
| --- | --- |
| ![Before work list](before/issue-work-list-macos.png) | ![After quadrant light](after/quadrant-light-full.png) |

### 时间块多视图

| 三日 | 周 |
| --- | --- |
| ![Three day](after/personal-three-day-light.png) | ![Week](after/personal-week-light.png) |

| 月 | 列表 grouped rows |
| --- | --- |
| ![Month](after/personal-month-light.png) | ![List](after/personal-list-light.png) |

### 暗色与 iPhone

| 三日暗色 | 四象限暗色完整矩阵 |
| --- | --- |
| ![Three day dark](after/personal-three-day-dark.png) | ![Quadrant dark](after/quadrant-dark-full.png) |

| iPhone 列表 | iPhone 四象限 |
| --- | --- |
| ![iPhone list](after/iphone-list-light.png) | ![iPhone quadrant](after/iphone-quadrant-light.png) |

## 实现摘要

- `docs/design/kshift-interaction-demo.html`
  - 扩展个人时间块粒度为 `day`、`threeDay`、`week`、`month`、`list`。
  - 小时轴渲染当前时间线、可拖拽时间块、空白小时创建入口与悬停落点反馈。
  - 新增 `movePersonalBlockToSlot`，校验 24:00 边界与时间重叠，并更新详情与统计。
  - 新增列表视图：自然日期分组、inset divider、选中行强调条和右侧详情联动。
  - 新增四象限视图：直接网格布局让上下轴标签与对应行中心对齐，全部任务在整页滚动中自然展开，不使用嵌套滚动裁切。
  - 视觉收口：常规紧急度不再显示裸 `·` 角标；列表与详情优先使用“紧急 / 重要 / 常规”文字标签；切换日期范围后详情不再停留在不可见旧时间块。
  - 修复点击列表行被 `.personal-body[data-personal-granularity]` 误判为粒度切换的问题，改用独立 `data-personal-granularity-view` 标记并限定按钮选择器。
  - `scenario=quadrant` 可直接恢复四象限验收现场。
- `docs/design/interaction-demo.md`
  - 补充 `quadrant` 场景、`threeDay` / `list` 粒度、拖拽规则与四象限判定规则。

## 功能与布局验证

本地静态服务：`http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html`

实际通过的关键路径：

- 点击列表行后 `aria-pressed="true"`，右侧详情标题、日期、时间段、类型和紧急度同步更新。
- `?scenario=quadrant&platform=macos` 直接打开四象限；分组计数为 `5 / 2 / 4 / 2`，点击任务打开现有编辑 Modal。
- 时间块从 `10:00` 拖到 `12:00` 成功，卡片位置、详情和 toast 同步更新。
- 拖到已占用时段保持原位，并提示“目标时段已有一个时间块，请换一个时间”。
- 2 小时时间块拖到 `23:00` 被阻止，并提示“时间块不能超出当天 24:00”。
- 切换日 / 三日 / 周 / 月 / 列表时，列数、小时槽、42 格月历、14 个列表日期组与提示文案均正确切换。
- 列表行点击、粒度按钮、四象限卡片与 `aria-pressed` 状态均已回归。

布局检查覆盖 `1440×900`、`1440×1120`、`1280×800`、`760×800`、`390×844`、亮色、暗色、`text=xxxl` 与 `platform=iphone`；文档级宽高均未溢出，四象限轴线与行中心实测对齐。

## 执行检查

| 检查 | 实际结果 |
| --- | --- |
| HTML 结构解析（Python `HTMLParser`） | PASS |
| 内联脚本语法（`node --check`） | PASS |
| Playwright 交互回归（列表、粒度、拖拽、防重叠、边界、四象限 Modal） | PASS |
| Playwright 布局与溢出检查（桌面 / 暗色 / iPhone / XXXL） | PASS |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `git diff --check` | PASS |

## 证据边界

- 本证据只覆盖 HTML 交互 Demo 的静态原型、视觉状态和本地交互，不代表 Swift / Rust 生产实现、持久化、同步或权限已经完成。
- 生产时间块数据模型仍由 Research #474 决定；Core 持久化、macOS/iOS 实现和最终 Acceptance 继续由 #476、#477、#478 跟踪。
- 四象限当前使用静态 Demo fixture 和固定 `DEMO_TODAY` 判定规则，用于验收信息架构与视觉密度，不构成生产排期算法。
