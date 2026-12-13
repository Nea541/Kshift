---
slug: /evidence/issue-363-ios-calendar-nav
title: Issue #363 — iPhone Calendar 风格顶部栏与底部导航证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iPhone
  - iOS Calendar
  - Navigation Bar
  - Bottom Dock
  - Interaction Demo
description: 记录 Issue #363 按 iOS Calendar 参考图重构 iPhone 顶部三段导航、底部日期/三图标/创建 dock、菜单与 bottom sheet 的视觉和交互证据。
---

# Issue #363 — iPhone Calendar 风格顶部栏与底部导航证据

## 结论

iPhone 个人计划已按用户提供的 iOS Calendar 参考图重构：

- 顶部是单一三段导航：左侧 44pt 圆形返回、中间 `December 2026` 双色大标题、右侧 44pt 圆形列表菜单。
- 顶部不再显示项目选择器、重建按钮或刷新/更多文字动作。
- 底部是单一 dock：左侧日期圆钮、中间三图标胶囊、右侧独立创建圆钮；三者同高、同轴对齐。
- 中间胶囊用日历 / 统计 / 详情图标替代文字 Tab，仍支持点击、左右滑动和方向键切换。
- 项目、刷新、今天、下一范围、日 / 周 / 月、筛选和业务对象入口收敛到右上列表菜单。
- 创建圆钮继续打开 bottom sheet；标题输入自动聚焦。

## Before / After

| Before | After（亮色） | After（深色） |
| --- | --- | --- |
| [旧版：导航栏 + 独立 FAB](before-ios-nav-fab-500x900.png) | [Calendar 风格顶部/底部导航](after-ios-calendar-nav-light-500x900.png) | [深色模式](after-ios-calendar-nav-dark-500x900.png) |

- [右上列表菜单](after-ios-calendar-nav-menu-light-500x900.png)
- [创建 bottom sheet](after-ios-calendar-nav-bottom-sheet-500x900.png)

## 实测布局

500×900 视口：

| 项目 | 结果 |
| --- | --- |
| 顶部导航高度 | 54px |
| 左 / 右圆形按钮 | 44×44px |
| 大标题视觉中心偏差 | 0px |
| 顶部公开控件数 | 2 个圆形按钮 + 1 个标题 |
| 底部 dock | 391px 宽，52px 高控件 |
| 左日期圆钮 | 52×52px |
| 中间三图标胶囊 | 235×52px |
| 右创建圆钮 | 52×52px |
| dock 三区 Y 轴对齐 | 是 |
| 右侧菜单 | 280×297.5px，完整位于设备框内 |
| 页面横向 / 纵向溢出 | 无 / 无 |

390×844、XXXL 字号视口：

- 顶部导航 331×54px，标题仍居中。
- dock 359px 宽；日期圆钮、三图标胶囊、创建圆钮依次为 52 / 203 / 52px。
- 右上菜单 280×297.5px，完整位于设备框内。
- 最小顶部触控目标 44px，底部圆钮 52px。
- 页面无横向或纵向溢出。

## 交互结果

[完整结果 JSON](ios-calendar-nav-results.json)：26/26 检查通过。

- 右上列表菜单可打开并同步 `aria-expanded`。
- 项目切换到 `Customer Follow-up` 后团队人员同步更新。
- 日 / 周 / 月粒度可从列表菜单切换。
- 类型 × 紧急度矩阵可从菜单打开，含 15 个筛选单元格。
- 创建圆钮打开 bottom sheet、遮罩显示、焦点进入标题。
- 左侧返回按钮推进到上一时间范围，并同步顶部月份/年份和底部日期圆钮。
- 左右滑动仍可从日程切到统计页。
- Console / page runtime exceptions：0。

## 验收 URL

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&v=ios-calendar-nav-final
```

菜单直达：

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&menu=open
```

## 证据边界

本轮只修改静态交互 Demo、Demo 说明和证据。未修改生产 SwiftUI。正式实现应使用原生 `NavigationStack`、toolbar/principal 标题、`Menu`、`TabView`/toolbar、圆形 Button 与 Sheet，并在真机复核安全区、动态字体、VoiceOver 和手势仲裁。
