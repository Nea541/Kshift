---
slug: /evidence/issue-363-liquid-glass-mobile
title: Issue #363 — Liquid Glass 浮动胶囊移动端导航证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iPhone
  - Liquid Glass
  - Floating Islands
  - Mobile UI
  - Calendar
  - Interaction Demo
description: 记录 Issue #363 的 Liquid Glass 浮动胶囊顶部导航、周数/公历农历辅助条、底部日期/操作/创建 dock 与搜索交互证据。
---

# Issue #363 — Liquid Glass 浮动胶囊移动端导航证据

## 结论

iPhone 个人计划已按 Mobile UI / Liquid Glass 浮动胶囊模型重构：

- 顶部是三个独立浮动岛屿：44pt 圆形上一月、`December / 2026` 双层级标题、44pt 圆形视图/列表入口。
- 年份使用弱化字号和浅灰色，月份保持大号粗体。
- 顶部下方是一周双历辅助条：ISO 周数、`M / T / W / T / F / S / S`、公历日号、农历日期。
- 底部是三个同轴操作岛：今天日期圆钮、日历/收件箱/搜索胶囊、独立创建圆钮。
- 项目、刷新、下一范围、统计、日/周/月、筛选和业务对象入口位于右上列表菜单。
- 全局搜索打开 Liquid Glass 面板，支持过滤时间块并跳转到详情。
- 创建圆钮继续打开 bottom sheet，标题输入自动聚焦。

## Before / After

| Before（平面 Calendar 导航） | After（Liquid Glass，亮色） | After（深色） |
| --- | --- | --- |
| [旧版](before-flat-calendar-nav-500x900.png) | [新版亮色](after-liquid-glass-light-500x900.png) | [新版深色](after-liquid-glass-dark-500x900.png) |

- [右上 Liquid Glass 菜单](after-liquid-glass-menu-500x900.png)
- [全局搜索面板](after-liquid-glass-search-500x900.png)
- [创建 bottom sheet](after-liquid-glass-bottom-sheet-500x900.png)

## 实测布局

500×900 视口：

| 项目 | 结果 |
| --- | --- |
| 顶部导航 | 363×54px |
| 顶部左 / 右圆形按钮 | 44×44px |
| 标题视觉中心偏差 | 0px |
| 月份字号 / 年份字号 | 30px / 21.6px |
| 一周辅助条 | 363×78px |
| ISO 周数 | 50 |
| 星期 / 农历标签 | 7 个星期缩写、7 个农历标签 |
| 底部 dock | 391×68px |
| 今天日期圆钮 | 52×52px，显示 `SUN 13` |
| 中间操作胶囊 | 235×52px，日历 / 收件箱 / 搜索 |
| 右创建圆钮 | 52×52px |
| 三区 Y 轴对齐 | 是 |
| 页面横向 / 纵向溢出 | 无 / 无 |

390×844、XXXL 字号视口：

- 顶部导航 331×54px，一周辅助条 331×78px，底部 dock 359px 宽。
- 今天圆钮 / 操作胶囊 / 创建圆钮依次为 52 / 203 / 52px。
- 搜索面板 331×405.4px，列表菜单 280×344.5px，均完整位于设备框内。
- 最小顶部触控目标 44px，底部操作目标 52px。
- 页面无横向或纵向溢出。

## Liquid Glass 实测

计算样式确认顶部圆钮、周历辅助条和底部操作岛均使用：

- 半透明渐变填充：`linear-gradient(145deg, rgba(255,255,255,.82), rgba(255,255,255,.56))`
- 背景模糊：`blur(28px) saturate(1.9)`
- 顶部内高光 `rgba(255,255,255,.88)` 与底部轻内阴影
- 分层投影 `0 10px 28px rgba(28,38,54,.13)` / `0 2px 7px rgba(28,38,54,.06)`
- 深色模式使用独立深色玻璃填充、边框和黑色分层投影

## 交互结果

[完整结果 JSON](liquid-glass-results.json)：38/38 检查通过。

- 点击周历日期后，选中状态、时间轴和范围标题同步更新；今天圆钮仍显示 `SUN 13`。
- 顶部上一月切换后，标题更新为 `November 2026`，今天圆钮保持今天。
- 点击今天圆钮恢复 `2026-12-13` 与 `December 2026`。
- 列表菜单打开、项目切换、统计入口和菜单关闭均正常。
- 全局搜索打开后自动聚焦输入框；无查询时显示 8 个时间块，搜索“复盘”收敛为 2 个结果，点击结果进入对应详情。
- 创建圆钮打开 bottom sheet，焦点进入标题。
- 左右滑动仍可切换页面。
- Console / page runtime exceptions：0。

## 验收 URL

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&v=liquid-glass
```

菜单直达：

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&menu=open
```

搜索直达：

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&search=open
```

## 证据边界

本轮只修改静态交互 Demo、Demo 说明和证据。未修改生产 SwiftUI。正式实现应使用原生 `NavigationStack` / toolbar、`Menu`、`TabView` / toolbar、`Button`、`searchable` 或原生搜索 presentation、Sheet，并在真机复核安全区、动态字体、VoiceOver、背景采样和手势仲裁。
