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
  - TickTick
  - Apple HIG
  - macOS
  - iPhone
description: 记录 Issue #479 在 HTML 交互 Demo 中落地日、三日、周、月、列表时间块与四象限任务 Review，并按 TickTick 移动端布局和 Apple HIG 重构 iPhone 体验的 Before/After 视觉与交互证据。
---

# Issue #479 — HTML Demo 日历多视图、时间块与四象限 Review

> 后续修正（Issue #483）：iPhone 个人计划底部导航已收敛为 `日程 / 统计 / 四象限 / 搜索`，`日 / 三日 / 周 / 月 / 列表` 统一由右上角视图菜单切换。本页保留 Issue #479 当时的验证记录与截图作为历史证据。

## 结论

PASS（本地静态 Demo 的交互与视觉自检完成，等待用户验收）。本次只迭代 HTML 交互 Demo、设计说明与证据，不修改 Swift、Rust、生产数据模型或同步合同。

第一轮交付完成：

- 个人时间块新增 `日 / 三日 / 周 / 月 / 列表` 五种粒度。
- 日、三日、周显示 06:00–24:00 小时轴、当前时间线、可点击空白小时和可拖拽时间块。
- 拖拽支持跨日期改期，并在重叠或超出 24:00 时阻止并给出错误提示。
- 月视图按月历展示每日时间块；列表视图按自然日期分组，采用 grouped rows 与内缩分割线，并禁用不适用于“全部时间块”的时间范围导航。
- 选择时间块后，详情面板与当前日期范围保持一致；切换粒度时优先保留仍然可见的选中项。
- 需求工单新增四象限 Review：按重要性（P0/P1）与紧急性（已逾期或 3 天内到期）分组，已完成任务不进入矩阵。
- 四象限卡片保留优先级、状态、负责人和日期，点击可打开现有任务编辑器进入 Review / 编辑。

第二轮移动端迭代完成：

- 依据 TickTick iOS 官方截图、帮助文档和 Apple HIG，重构 iPhone 顶部导航、日期条、时间轴、月历、列表、四象限与底部导航。
- 详情见 [TickTick 移动端布局与 Apple HIG 调研](mobile-layout-research.md)。

## Before / After：初始交付

Before 截取自 `origin/main@46abf6ef`；After 截取自 Issue #479 工作树本地静态服务。

| Before：仅日 / 周 / 月，详情与日期脱节 | After：日 / 三日 / 周 / 月 / 列表与同步详情 |
| --- | --- |
| ![Before personal day](before/personal-day-macos.png) | ![After personal day](after/personal-day-light.png) |

| Before：需求工单无四象限入口 | After：四象限 Review 全貌 |
| --- | --- |
| ![Before work list](before/issue-work-list-macos.png) | ![After quadrant light](after/quadrant-light-full.png) |

### 时间块多视图（macOS）

| 三日 | 周 |
| --- | --- |
| ![Three day](after/personal-three-day-light.png) | ![Week](after/personal-week-light.png) |

| 月 | 列表 grouped rows |
| --- | --- |
| ![Month](after/personal-month-light.png) | ![List](after/personal-list-light.png) |

| 三日暗色 | 四象限暗色完整矩阵 |
| --- | --- |
| ![Three day dark](after/personal-three-day-dark.png) | ![Quadrant dark](after/quadrant-dark-full.png) |

## 移动端布局迭代（TickTick 参考 + Apple HIG）

移动端 Before 截取自上一轮 Demo commit `57148b5`；After 截取自当前 Issue #479 工作树。

| Before：大标题 + 卡片式周条 + 桌面缩窄时间轴 | After：TickTick 式紧凑头部 + 开放日期条 + 白底时间轴 |
| --- | --- |
| ![Before iPhone day](before/iphone-day-pre-ticktick.png) | ![After iPhone day](after/iphone-day-light.png) |

| Before：日期分组卡片 + 顶部多段胶囊 | After：白色日期卡 + 蓝色右侧时间 + 五 Tab Bar |
| --- | --- |
| ![Before iPhone list](before/iphone-list-pre-ticktick.png) | ![After iPhone list](after/iphone-list-light.png) |

| Before：桌面表单纵向堆叠、状态栏挤压 | After：TickTick 式 2×2 四象限 + 需求视图 Tab Bar + FAB |
| --- | --- |
| ![Before iPhone quadrant](before/iphone-quadrant-pre-ticktick.png) | ![After iPhone quadrant](after/iphone-quadrant-light.png) |

### iPhone 其他验收状态

| 三日时间轴 | 周时间轴（7 列可见） |
| --- | --- |
| ![iPhone three day](after/iphone-three-day-light.png) | ![iPhone week](after/iphone-week-light.png) |

| 月视图周带 | 四象限暗色 |
| --- | --- |
| ![iPhone month](after/iphone-month-light.png) | ![iPhone quadrant dark](after/iphone-quadrant-dark.png) |

| 视图与时间范围菜单 | 四象限规则展开 |
| --- | --- |
| ![iPhone view menu](after/iphone-view-menu.png) | ![iPhone quadrant rules](after/iphone-quadrant-rules.png) |

## 实现摘要

- `docs/design/kshift-interaction-demo.html`
  - 扩展个人时间块粒度为 `day`、`threeDay`、`week`、`month`、`list`。
  - 时间轴渲染当前时间线、可拖拽时间块、空白小时创建入口与悬停落点反馈；所有小时标签、时段和日期列改为显式 grid 行列，修复时间标签错入日列的问题。
  - 新增 `movePersonalBlockToSlot`，校验 24:00 边界与时间重叠，并更新详情与统计。
  - 日、三日、周在 iPhone 上使用左侧时间 gutter + 单一圆角白色日列表面；周视图在窄屏内完整显示 7 列，时间块以 3 行标题上限和类型色保持可读。
  - 月视图在 iPhone 上使用 6 条圆角周带、日期圆钮与类型色条；点击日期进入该日时间轴；桌面端继续保留月历事件 Chip 与日期跳转提示。
  - 列表视图按自然日期分组，桌面使用 inset divider；iPhone 使用白色日期卡，标题与类型/时长在左、蓝色时间范围在右。
  - iPhone 顶部为紧凑三段栏：左侧导航菜单、中间标题与范围副标题、右侧视图与时间范围菜单；底部为 `时间块 / 列表 / 统计 / 四象限 / 搜索` 五指浮动 Tab Bar，支持方向键切换与 44pt 热区。
  - 独立强调色 FAB 位于 Tab Bar 上方右侧，打开现有创建 bottom sheet；详情/统计页隐藏 FAB。
  - 四象限桌面端使用轴线与行中心对齐的直接网格；iPhone 使用 TickTick 式 2×2 白底卡片、编号色头、紧凑任务行、规则展开、底部需求视图 Tab Bar 与新建 FAB。
  - 视觉收口：常规紧急度不再显示裸 `·` 角标；列表与详情优先使用“紧急 / 重要 / 常规”文字标签；切换日期范围后详情不再停留在不可见旧时间块；XXXL 下对导航、列表、四象限和大标题应用动态字号。
  - `scenario=quadrant` 可直接恢复四象限验收现场。
- `docs/design/interaction-demo.md`
  - 补充 `quadrant` 场景、`threeDay` / `list` 粒度、拖拽规则、四象限判定规则、iPhone TickTick 式布局与 Apple HIG 落地边界。
- `docs/evidence/issue-479-demo-calendar-quadrant/mobile-layout-research.md`
  - 记录 TickTick App Store / Help Center 与 Apple HIG 的来源、观察结论、Demo 映射、取舍和证据边界。

## 功能与布局验证

本地静态服务：`http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html`

实际通过的关键路径：

- 点击列表行后 `aria-pressed="true"`，右侧详情标题、日期、时间段、类型和紧急度同步更新；iPhone 点击列表行进入详情时保持“列表”Tab 选中，再点“列表”Tab 可返回。
- `?scenario=quadrant&platform=macos` 直接打开四象限；分组计数为 `5 / 2 / 4 / 2`，点击任务打开现有编辑 Modal。
- `?scenario=quadrant&platform=iphone` 显示 2×2 卡片和全部 13 项未完成任务；规则可展开，任务点击可打开编辑器；底部需求视图 Tab、左上下拉菜单、右上更多菜单和 FAB 均可用。
- 时间块从 `10:00` 拖到 `12:00` 成功，卡片位置、详情和 toast 同步更新；iPhone 预览中同样通过。
- 拖到已占用时段保持原位，并提示“目标时段已有一个时间块，请换一个时间”；2 小时时间块拖到 `23:00` 被阻止，并提示“时间块不能超出当天 24:00”。
- 切换日 / 三日 / 周 / 月 / 列表时，列数、小时槽、42 格月历、6 个周带、14 个列表日期组与提示文案均正确切换。
- 周视图与三日视图的日期条与时间轴列对齐；月视图隐藏独立日期条；点击月历日期在 iPhone 上直接进入该日单日时间轴。
- iPhone 视图菜单可切换五种粒度、切换上下时间范围和回到今天；左导航菜单可切换项目、业务对象、筛选、刷新与统计。
- iPhone 底部五指 Tab Bar 支持点击和 `←` / `→` 切换；搜索作为尾部 Tab 打开材质搜索面板并能跳转到详情；详情/统计页隐藏 FAB。
- 平台在 macOS / iPhone 之间切换时，个人时间轴与四象限会重新布局并使用正确行列偏移；Windows 预览无文档级溢出。
- 布局检查覆盖 `1440×900`、`1440×1120`、`1280×800`、`760×800`、`390×844`、亮色、暗色、`text=xxxl` 与 `platform=macos|iphone|windows`；文档与设备框均无横向或纵向溢出。
- iPhone 设备基准：iPhone 18 Pro `1206×2622px @3x = 402×874pt`；`device-frame` 外尺寸 `416×888px`（含 7px bezel），内部内容视口 `402×874px`。

## 执行检查

| 检查 | 实际结果 |
| --- | --- |
| HTML 结构解析（Python `HTMLParser`） | PASS |
| 内联脚本语法（`node --check`） | PASS |
| Playwright 交互回归（桌面 / iPhone、五粒度、菜单、Tab Bar、拖拽、防重叠、边界、四象限 Modal） | PASS |
| Playwright 布局与溢出检查（桌面 / 暗色 / iPhone / Windows / XXXL） | PASS |
| Chrome iPhone 设备尺寸实测（`1440×1000` / `1440×900` / `1280×800` / `390×844`） | PASS — `clientWidth=402`、`clientHeight=874`、外框 `416×888`；页面无文档级溢出，空间不足时仅 `.lab-stage` 内部滚动 |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| Issue 关系审计（#479） | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

## 证据边界

- 本证据只覆盖 HTML 交互 Demo 的静态原型、视觉状态和本地交互，不代表 Swift / Rust 生产实现、持久化、同步或权限已经完成。
- 生产时间块数据模型仍由 Research #474 决定；Core 持久化、macOS/iOS 实现和最终 Acceptance 继续由 #476、#477、#478 跟踪。
- TickTick 调研基于 2026-12-19 可访问的官方 App Store、官网素材与帮助中心文档，不代表 TickTick 当前所有版本或所有自定义 Tab 配置；未复制其品牌资产或截图到仓库。
- 四象限当前使用静态 Demo fixture 和固定 `DEMO_TODAY` 判定规则，用于验收信息架构与视觉密度，不构成生产排期算法。
