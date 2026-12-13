---
slug: /evidence/issue-363-iphone-planner-tabs
title: Issue #363 — iPhone 个人计划底部分页与统计模块证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iPhone
  - Personal Planner
  - Bottom Navigation
  - Statistics
  - Interaction Demo
  - Acceptance
description: 记录 Research #363 的 iPhone 个人计划底部导航切页、排期统计模块和完整详情页静态交互证据。
---

# Issue #363 — iPhone 个人计划底部分页与统计模块证据

## 结论

iPhone 个人计划已从纵向堆叠的“时间轴 + 排期列表 + 详情”改为单页完整布局：

- 底部导航：`日程 / 统计 / 详情`
- 每页独占底部导航以上的可用高度，并在页面内部滚动
- 点击时间块会进入详情页
- iPhone 月视图使用 7 列紧凑格和数量徽标，不再横向溢出
- 桌面端将原“排期列表”替换为“排期统计”模块，并保留完整时间块详情

## Before / After

- [Before：iPhone 纵向堆叠布局](before-iphone-planner-500x900.png)
- [After：iPhone 日程页](after-iphone-schedule-500x900.png)
- [After：iPhone 统计页](after-iphone-stats-500x900.png)
- [After：iPhone 详情页，深色](after-iphone-detail-dark-500x900.png)
- [After：iPhone 月视图](after-iphone-month-500x900.png)
- [After：桌面统计模块 1440×1000](after-desktop-stats-1440x1000.png)
- [After：Windows 统计模块 1280×800](after-windows-stats-1280x800.png)

## 交互结果

[iphone-planner-tabs-results.json](iphone-planner-tabs-results.json) 记录 33/33 检查通过：

- 底部导航在 iPhone 常驻，三个标签均至少 48px 高
- 日程、统计、详情三个页面互斥显示
- 统计页完整显示已规划时长、目标进度、紧急度和活动类型分布
- 详情页完整显示日期、时间、时长、类型、紧急度和可见性
- 点击时间块自动进入详情页
- iPhone 月视图格宽 353px，无页面或时间轴横向溢出
- 桌面端底部导航隐藏，统计与详情卡片同时显示
- 已移除原 `data-personal-list` 长列表和 `renderPersonalList()` 路径

## iPhone 布局指标

| 项目 | 结果 |
| --- | --- |
| Viewport | 430×900 |
| Personal page body | 504px |
| Bottom navigation | 58px |
| Personal toolbar | 55px |
| Matrix touch target | 44×44px |
| Workspace status bar | 隐藏 |
| 页面横向溢出 | 无 |
| Runtime exception | 0 |

## 验收 URL

```text
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=schedule
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=stats
?scenario=personalDay&platform=iphone&project=Customer%20Follow-up&page=detail&block=PB-009
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=schedule&granularity=month
```

## 边界

本轮仅更新静态交互 Demo、Demo 说明与验收证据，不修改生产 SwiftUI。生产实现需使用原生 SwiftUI `TabView` / 底部 Tab bar，并从真实个人计划数据计算统计值。
