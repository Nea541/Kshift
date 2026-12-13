---
slug: /evidence/issue-363-personal-planner
title: 个人空间时间块原型验收证据
type: evidence
status: review
updated: "2026-12-11"
owner: "@wyz541"
keywords:
  - Personal Planner
  - Time Block
  - Interaction Demo
  - Acceptance
description: 记录 Research #363 的个人空间、时间块、类型×紧急度矩阵和日/周/月粒度静态交互证据。
---

# 个人空间时间块原型验收证据

结论：静态 Demo 已实现个人空间默认置顶、个人 / 团队切换、日 / 周 / 月时间范围、点击空白小时创建时间块、活动类型背景色、独立紧急度标记和类型 × 紧急度矩阵筛选。个人计划顶部已移除标题、上下文、说明和所有装饰框，只保留矩阵提示、日 / 周 / 月、上一范围、今天和下一范围控件作为工具栏；右侧常驻矩阵卡也已收进“矩阵提示”浮层，展开时不改变时间轴画布宽度。桌面 1440×1000、Windows 1280×800 与 iPhone 390×844 XXXL 暗色预览完成浏览器检查；真实 App、真机、VoiceOver、生产持久化和权限验收未运行。

## 1. 证据对象

- 来源讨论：[Discussion #362](https://github.com/Nea541/Kshift/discussions/362)
- Research：[#363](https://github.com/Nea541/Kshift/issues/363)
- Demo：[`docs/design/kshift-interaction-demo.html`](../../design/kshift-interaction-demo.html)
- 使用说明：[`docs/design/interaction-demo.md`](../../design/interaction-demo.md)
- Pages 直达：<https://nea541.github.io/Kshift/kshift-interaction-demo.html?scenario=personalDay>

Demo URL 参数：

```text
?scenario=personalDay&granularity=day
?scenario=personalDay&granularity=week
?scenario=personalDay&granularity=month
?scenario=personalDay&platform=iphone&theme=dark&text=xxxl
?scenario=personalDay&platform=windows&granularity=week
?scenario=personalDay&platform=macos&matrix=open
```

## 2. Before / After

Before：`origin/main` 的交互 Demo 默认进入团队需求工单，没有个人空间、时间块、类型 × 紧急度矩阵或日 / 周 / 月个人排期。

After：Demo 默认进入个人空间；“个人时间块”始终置顶，个人 / 团队可随时切换，并提供日 / 周 / 月时间块与矩阵筛选。

| 状态 | 证据 |
| --- | --- |
| Before：origin/main 默认需求工单 | [`before-origin-default-1440x1000.png`](before-origin-default-1440x1000.png) |
| After：个人日视图 | [`after-personal-day-1440x1000.png`](after-personal-day-1440x1000.png) |
| After：个人周视图 | [`after-personal-week-1440x1000.png`](after-personal-week-1440x1000.png) |
| After：个人月视图 | [`after-personal-month-1440x1000.png`](after-personal-month-1440x1000.png) |
| After：Windows 周视图 1280×800 | [`after-personal-week-windows-1280x800.png`](after-personal-week-windows-1280x800.png) |
| After：iPhone XXXL 暗色首屏 | [`after-personal-iphone-xxxl-dark-390x844.png`](after-personal-iphone-xxxl-dark-390x844.png) |
| After：iPhone 时间轴 | [`after-personal-iphone-timeline-390x844.png`](after-personal-iphone-timeline-390x844.png) |
| After：iPhone 排期列表与详情 | [`after-personal-iphone-matrix-390x844.png`](after-personal-iphone-matrix-390x844.png) |
| Before：右侧常驻矩阵卡 | [`before-personal-matrix-card-1440x1000.png`](before-personal-matrix-card-1440x1000.png) |
| After：矩阵提示关闭 | [`after-personal-matrix-hint-closed-1440x1000.png`](after-personal-matrix-hint-closed-1440x1000.png) |
| After：矩阵提示浮层展开 | [`after-personal-matrix-hint-open-1440x1000.png`](after-personal-matrix-hint-open-1440x1000.png) |
| After：iPhone 矩阵提示关闭 | [`after-personal-matrix-hint-iphone-xxxl-dark.png`](after-personal-matrix-hint-iphone-xxxl-dark.png) |
| After：iPhone 矩阵提示展开 | [`after-personal-matrix-popover-iphone-xxxl-dark.png`](after-personal-matrix-popover-iphone-xxxl-dark.png) |

### 2.1 顶部工具栏-only 修正

上一版虽然移除了蓝色边框，但仍保留三行描述：`个人空间 · 默认置顶 · 不进入团队项目`、大标题和说明段。这些信息与左侧导航、当前对象和实际任务重复，仍然占据内容首屏。

本轮将顶部区域彻底收敛为工具栏：

- 删除上下文标签、标题和说明段。
- 顶部只保留“矩阵提示”、日 / 周 / 月 segmented control，以及上一范围、今天、下一范围。
- 工具条使用透明背景和一条底部分隔线，不再承载任何说明文案。
- 桌面端工具条高度 43px；iPhone XXXL 下矩阵提示独占一行、分段控件独占一行，全部控件仍可见。
- 当前日期范围由时间轴卡片标题表达，不再在顶部重复。

| Before：标题与说明占两行 | After：仅工具栏，亮色 | After：深色 |
| --- | --- | --- |
| [`before-personal-toolbar-only-1440x1000.png`](before-personal-toolbar-only-1440x1000.png) | [`after-personal-day-1440x1000.png`](after-personal-day-1440x1000.png) | [`after-personal-toolbar-only-dark-1440x1000.png`](after-personal-toolbar-only-dark-1440x1000.png) |

| After：1180×800 | After：iPhone XXXL 暗色 |
| --- | --- |
| [`after-personal-toolbar-only-1180x800.png`](after-personal-toolbar-only-1180x800.png) | [`after-personal-toolbar-only-iphone-xxxl-dark.png`](after-personal-toolbar-only-iphone-xxxl-dark.png) |

CDP 实测：1440×1000 和 1180×800 的工具条均为 43px；iPhone XXXL 为 158px，其中矩阵提示 44px、segmented control 50px。DOM 中不存在 `.personal-hero`、标题、说明或 `.personal-space-badge`，所有视口均无横向溢出。

### 2.2 矩阵提示浮层

上一版把“类型 × 紧急度”矩阵作为右侧常驻卡片，和排期列表、详情一起持续占用画布宽度。矩阵主要承担解释和组合筛选，不应成为固定工作区。

本轮修正：

- 删除右侧常驻矩阵卡；“矩阵提示”按钮进入页头动作区。
- 点击按钮展开浮层；展开前后时间轴画布宽度均为 795px，不产生布局位移。
- 浮层包含类型图例、5 × 3 矩阵、当前筛选和清除入口。
- 矩阵筛选后按钮回显“专注 × 紧急”等当前组合，浮层保持打开。
- 点击浮层外部或按 Escape 收起；关闭按钮把焦点还给提示按钮。
- iPhone 390×844 XXXL 下浮层完整落在视口内，个人计划可见控件最小高度保持 44px。

| Before：右侧常驻矩阵 | After：提示按钮关闭 | After：浮层展开 |
| --- | --- | --- |
| [`before-personal-matrix-card-1440x1000.png`](before-personal-matrix-card-1440x1000.png) | [`after-personal-matrix-hint-closed-1440x1000.png`](after-personal-matrix-hint-closed-1440x1000.png) | [`after-personal-matrix-hint-open-1440x1000.png`](after-personal-matrix-hint-open-1440x1000.png) |

## 3. 验收能力

- 个人空间是默认入口，“个人时间块”在业务对象列表中先于团队对象出现。
- 顶部“个人空间 / 团队空间”切换不改变个人 fixture；团队工作列表不包含个人时间块。
- 日视图为单日 06:00–24:00 小时轴；周视图为 7 天 × 小时网格；月视图为月历加按周分组的排期列表。
- 点击空白小时打开时间块编辑器，可填写标题、日期、开始时间、时长、活动类型和紧急度。
- 五种活动类型通过背景色区分：专注、沟通、恢复、个人、整理。
- 紧急度使用独立角标 `!!` / `!` / `·` 和文字，不把背景色作为唯一信息。
- “类型 × 紧急度”矩阵通过页头“矩阵提示”按钮展开，不常驻占位；点击单元格后时间块、排期列表和底部摘要同步过滤。
- iPhone XXXL 下个人计划内可见控件最小高度为 44px；页面无横向文档溢出。

## 4. 实际检查与结果

```text
HTMLParser
PASS — html_parse=PASS

node --check /tmp/kshift-interaction-demo-personal.js
PASS — JavaScript syntax valid

Chrome DevTools Protocol · 1440×1000
PASS — 48 项交互与布局检查，结果见 smoke-results.json

Chrome DevTools Protocol · iPhone 390×844 XXXL 暗色
PASS — documentWidth=390、clientWidth=390、contentWidth=359、无横向溢出
PASS — personal planner 可见控件最小高度 44px

Chrome DevTools Protocol · personal toolbar
PASS — 1440×1000 / 1180×800 toolbar 高 43px
PASS — 顶部不存在 hero、标题、说明或 context badge DOM
PASS — 日 / 周 / 月切换保持选中状态并恢复
PASS — iPhone XXXL toolbar 纵向重排为 158px，无横向溢出

显式验证
PASS — 相同活动类型的背景色不因紧急度不同而变化
PASS — 重要与紧急分别使用 “!” 与 “!!” 独立标记
PASS — 矩阵筛选“专注 × 紧急”后，月视图列表从 27 项降至 3 项
PASS — 新建个人时间块后，团队工作列表不包含该标题
PASS — 个人 / 团队切换后个人时间块仍保留
PASS — 矩阵提示默认关闭，点击后展开且获得键盘焦点
PASS — 浮层展开前后时间轴画布宽度保持 795px
PASS — 矩阵筛选后提示按钮回显“专注 × 紧急”，浮层保持打开
PASS — 关闭按钮收起浮层并把焦点还给提示按钮
PASS — 点击浮层外部或按 Escape 收起，Escape 后焦点回到提示按钮
PASS — 外围 lab-header + scenario-strip 高度 83px
```

机器可读结果：

- [`smoke-results.json`](smoke-results.json)：48 项桌面交互检查。
- [`mobile-matrix-hint-results.json`](mobile-matrix-hint-results.json)：iPhone 390×844 矩阵提示浮层与无布局位移检查。
- [`mobile-layout-results.json`](mobile-layout-results.json)：上一轮 iPhone 基础布局检查。

## 5. 结论边界

本轮只验证静态 HTML 的信息架构、交互路径和浏览器布局，不证明以下内容：

- 个人空间的正式数据模型、持久化、同步、ACL、审计或跨设备冲突处理。
- Local App 中的 SwiftUI / Rust / gpui 实现。
- iPhone、Windows 真机、VoiceOver、系统 Increase Contrast 或 Reduce Transparency。
- 个人内容是否永远不进入团队报表、GitHub 写回或组织级审计；这需要后续 Decision。
- Option A / B / C 的最终选择。Demo 使用独立 fixture 仅用于验证“个人默认与团队隔离”的交互假设，不替 Decision owner 做实现决策。

## 6. 待验收

- [ ] 查看日 / 周 / 月三个入口，确认时间粒度表达。
- [ ] 点击空白小时创建一条时间块，确认类型背景与紧急度标记分离。
- [ ] 点击“矩阵提示”，确认浮层展开不挤占时间轴；组合筛选后按钮回显当前矩阵。
- [ ] 切换团队空间再返回，确认个人 / 团队边界与上下文保留符合预期。
- [ ] 在 iPhone 和 Windows 预览中确认布局、触控与可读性。
- [ ] 在 Discussion #362 记录“通过 / 问题 / 阻塞”及最终数据模型选择。
