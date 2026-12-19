---
slug: /evidence/issue-479-demo-calendar-quadrant/mobile-layout-research
title: Issue #479 — TickTick 移动端布局与 Apple HIG 调研
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - TickTick
  - Apple HIG
  - iPhone
  - Calendar
  - Eisenhower Matrix
  - Interaction Demo
description: 记录对 TickTick iOS 官方入口与帮助文档、Apple Human Interface Guidelines 的移动端布局调研，以及落地到 Issue #479 HTML 交互 Demo 的映射与取舍。
---

# Issue #479 — TickTick 移动端布局与 Apple HIG 调研

## 调研范围与方法

调研日期：2026-12-19。目标不是复刻 TickTick 品牌，而是确认其移动端的信息架构、密度和导航模式，再用 Apple HIG 约束控件语义、材质层级、触控目标与无障碍反馈。

已查看的官方来源：

- [TickTick App Store 官方页面](https://apps.apple.com/us/app/ticktick-to-do-list-calendar/id626144601)（Appest Limited，2026-12-19 查询时版本 `8.3.10`，官方页面展示了 10 张 iPhone 截图）。
- [TickTick Help Center — Calendar](https://help.ticktick.com/articles/7055782166172532736)、[Week View](https://help.ticktick.com/articles/7055782149730861056)、[Month View](https://help.ticktick.com/articles/7055782128335716352)、[List View](https://help.ticktick.com/articles/7055782110086299648)。
- [TickTick Help Center — How to Use Eisenhower Matrix](https://help.ticktick.com/articles/7055782055577124864)、[How to Edit the Rules](https://help.ticktick.com/articles/7055782040439881728)、[Create and Manage Eisenhower Matrix Views](https://help.ticktick.com/articles/7519291357756653568)。
- [TickTick Help Center — Design Principles](https://help.ticktick.com/articles/7054327235582361600) 与 [Calendar View Options](https://help.ticktick.com/articles/7055782085826445312)。
- Apple Human Interface Guidelines：[Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)、[Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)、[Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables)、[Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)、[Materials](https://developer.apple.com/design/human-interface-guidelines/materials)、[Layout](https://developer.apple.com/design/human-interface-guidelines/layout)。

说明：本次调研基于官方公开商店截图、官方首页移动端素材和帮助中心文档；没有登录真实 TickTick 账号，也没有进行逐屏录屏。外部产品界面会随版本和 Tab Bar 自定义变化，下面的规则用于指导 Demo 的布局方向，不当作 TickTick 的永久规范。

## 关键发现

### 1. 顶部与导航结构

TickTick iOS 的日历界面采用克制的三层结构：

1. 顶部是紧凑标题栏：左侧圆形菜单按钮、中间单行标题（周/月视图显示月份与年份）、右侧视图切换和更多操作。
2. 标题下方是日期条或月历，而不是多层卡片和工具栏的堆叠。
3. 底部是浮动的顶部级 Tab Bar，新建操作使用独立的强调色圆形 FAB，悬在 Tab Bar 上方。

App Store 截图中，月/周日历顶部标题为居中单行，左右按钮为 44pt 左右的圆形点击区域；周视图的时间刻度位于内容卡片左侧的浅色 gutter，日期列位于白色内容表面；月视图以周带为单位展示月份；Eisenhower Matrix 使用 2×2 白色卡片和带颜色的象限标题。

### 2. 时间块与日历视图

TickTick 官方帮助将移动端 Week View 分为两种布局：

- **Timeline layout**：上方为全天任务条，下方为垂直时间轴；时间轴适合横向比较一周中每一天的时间块。
- **Grid layout**：把一周拆成 8 个区块，更适合在手机上快速看整周安排。

同时，移动端明确提供 Day View 与 3-Day View，用于聚焦更短的时间范围。List View 是移动端专有的日程列表，并支持可选 Timeline 展示。Month View 以整月概览和任务密度为主，适合回顾与计划。

这组信息支持我们保留 `日 / 三日 / 周 / 月 / 列表` 五种粒度，但需要按移动端屏幕重新组织：

- 日、三日、周使用“左侧时间 gutter + 右侧连续日期列”的时间轴，而不是把桌面网格缩小。
- 周视图在窄屏内保持 7 列可见；时间块只保留标题和类型色，时间与紧急度等次要信息在详情中查看。
- 月视图不再叠加独立日期条和 42 个独立边框小卡，而是用 6 条圆角周带、日期圆钮和活动类型色条表达密度。
- 列表视图使用按日期分组的白色卡片，标题在左、时间范围在右；避免把桌面端的密集表格直接压进手机宽度。

### 3. 四象限（Eisenhower Matrix）

TickTick 将 Eisenhower Matrix 作为顶层功能入口，可从底部 Tab Bar 进入，也可配置到其他位置。官方 iPhone 截图显示：

- 2×2 白色圆角卡片，卡片之间用间距分层，不使用粗描边。
- 每个象限使用带编号的彩色圆点和彩色标题；任务行直接放在卡片内，不再为每个任务套一层独立卡片。
- 任务标题支持两到三行；日期、紧急度等元数据使用更小的次级文字。
- 点击任务进入任务详情/编辑；矩阵只是任务的一种视图，不创建重复任务。
- 规则与“显示已完成”等选项进入右上角更多菜单，不在内容区堆叠大段说明。

### 4. 材质、密度与 Apple HIG 约束

TickTick 移动端的视觉核心是“低噪音的白色内容表面 + 浅灰页面背景 + 单一强调色 + 少量语义色”，而不是多层彩色毛玻璃。Apple HIG 进一步要求：

- **Tab bars**：底部浮动；用 Tab Bar 做顶层导航而非页面内动作；包含标签，允许尾部搜索 Tab；不要无故隐藏或禁用 Tab。
- **Toolbars**：标题、导航控制和操作要分组，项目过多时进入 More 菜单，避免工具栏拥挤。
- **Lists and tables**：使用 grouped 风格、分组标题与间距；文字简短，避免截断关键信息，选择后提供清晰反馈。
- **Buttons**：一般按钮热区至少 `44×44pt`；一个视图只保留一到两个真正突出的主操作。
- **Materials**：材质用于导航与浮层，内容层必须保证可读性与对比度，避免装饰性毛玻璃。

## 设备基准

- Kshift 当前默认 iOS 测试机型为 iPhone 18 Pro（`iPhone19,2`）：模拟器主屏 `1206×2622px @3x`，即 `402×874pt`。
- Demo 的 iPhone 设备框按该逻辑视口固定，外框 `7px` 计入 bezel 后为 `416×888px`；窗口不足时由画布滚动，不压缩设备分辨率。

## Demo 落地映射

| 维度 | TickTick 移动端模式 | Apple HIG 约束 | Issue #479 Demo 落地 |
| --- | --- | --- | --- |
| 顶部栏 | 居中单行标题 + 左右圆形按钮 + 更多菜单 | Toolbar 分组、标题清晰、不堆叠多层 | 左侧项目/对象导航圆钮、中间标题 + 范围副标题、右侧视图/时间范围菜单；所有按钮 ≥44pt |
| 日期导航 | 日历顶部日期条；3 日、周视图列对齐 | 文字可读、避免截断、选中态明确 | 周号 + 7 日条 / 3 日条；选中日使用系统蓝圆；有事件显示圆点；月视图隐藏独立日期条 |
| 时间轴 | 时间 gutter + 白色内容面板 + 柔和色块；周视图 7 列 | 内容优先、减少嵌套容器、隐藏次要信息 | 移除重复日期表头；7 列在手机宽度内可见；周视图只保留标题；当前时间线移入 gutter 语义 |
| 月视图 | 月度概览和按周组织的任务密度 | 使用分组与间距表达层级 | 6 条圆角周带，日期圆钮 + 类型色条 + `+N`；点击日期进入该日时间轴 |
| 列表 | 定时任务列表 / 时间线 | 分组列表、选择反馈、避免关键字段截断 | 按日白色卡片；标题 + 类型/时长在左，蓝色时间范围在右；保留分组内缩分隔线 |
| 底部导航 | 浮动 Tab Bar + 独立 FAB | Tab 可带标签、44pt 热区、顶层页面导航 | 单一浮动四项 Tab Bar：日程 / 统计 / 四象限 / 搜索；日 / 三日 / 周 / 月 / 列表统一由右上角视图菜单切换；每项有图标和短标签；独立强调色 FAB |
| 四象限 | 2×2 白底卡片、编号色头、任务直接排列 | 避免双层卡片、任务可读、颜色不作唯一语义 | 2×2 卡片、编号色头、紧凑任务行；规则可展开；底部 5 个需求视图 Tab；点击任务打开编辑器 |
| 材质 | 内容实色、导航层轻量材质 | 材质只辅助层级、保证对比度 | 内容卡片全部实色；模糊与半透明仅用于顶部圆钮、Tab Bar 和弹出菜单 |

## 取舍与不复刻的部分

- **不复制品牌资产**：不下载或提交 TickTick 的插画、图标、截图或品牌色；使用 Apple 系统语义色与 Demo 自己的线性 SVG 图标。
- **不照搬纯图标 Tab Bar**：TickTick 的部分版本使用图标-only Tab Bar；为符合 Apple HIG 的清晰度建议，Demo 为 4 个顶层 Tab 添加了短文字标签，并保留 `aria-label` 与 44pt 热区。
- **单一视图导航**：时间轴、月历和列表都是个人时间块的不同视图，统一由右上角视图菜单切换；底部 Tab Bar 只负责顶层页面切换，避免两个导航系统表达同一视图层级。
- **不使用假复选框**：未实现可切换完成态的 Demo 卡片不画圆圈复选框，避免用户误以为可在此直接完成任务；任务仍通过点击进入编辑器。
- **四象限保留规则入口**：TickTick 将规则收进更多菜单；Demo 保留一个 `规则` 文字按钮和可展开说明，便于验收信息架构与判定逻辑。
- **大字号折中**：XXXL 下缩放顶部标题、列表文字、四象限任务和多 Tab 标签；周视图时间块限制最大字号以避免在 7 列网格中再次产生不可读的挤压，完整信息在详情页可读。

## 证据边界

本调研只作为 HTML 交互 Demo 的视觉与交互依据，不代表 TickTick 生产行为、Apple 正式认证或 Kshift 生产实现。真实实现仍需在 SwiftUI / AppKit / UIKit 中依据 Active Spec 和平台能力重新验证；生产时间块模型仍以 Research #474 的决策为准。
