---
slug: /evidence/issue-363-ios-nav-fab
title: Issue #363 — iPhone 导航与独立新建 FAB 证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iPhone
  - NavigationStack
  - Navigation Bar
  - Floating Action Button
  - Bottom Sheet
  - Interaction Demo
description: 记录 Issue #363 iPhone 个人计划采用标准内联导航栏、右下角 52pt 新建 FAB 与 bottom sheet 的亮色、深色和自动化验收证据。
---

# Issue #363 — iPhone 导航与独立新建 FAB 证据

## 结论

iPhone 个人计划已按 iOS 导航层级收紧：

- 顶部为 44pt 标准内联导航栏，无整条项目选择器大胶囊、边框或阴影。
- 项目标题使用居中的原生 `select` 菜单；刷新和更多是两个 44×44pt trailing actions。
- 顶部不再提供创建按钮。
- 新建改为右下角独立 52×52pt 圆形 FAB，位于悬浮底部 Tab 上方，安全间距为 17px。
- FAB 仍打开原有 bottom sheet；标题字段自动获得焦点，遮罩、关闭和下滑路径保留。
- 刷新、更多菜单、项目切换和左右滑动切页均实际触发并通过 DOM 状态校验。

## Before / After

| Before | After（亮色） | After（深色） |
| --- | --- | --- |
| [旧版：顶部大胶囊包含新建](before-ios-navbar-500x900.png) | [新版：标准导航栏 + FAB](after-ios-nav-fab-light-500x900.png) | [新版深色](after-ios-nav-fab-dark-500x900.png) |

[打开 FAB 后的 bottom sheet](after-ios-fab-bottom-sheet-light-500x900.png)

## 实测布局

500×900 视口：

| 项目 | 结果 |
| --- | --- |
| 导航栏高度 | 44px |
| 标题视觉中心偏差 | -1px |
| trailing actions | 2 × 44×44px |
| 顶部创建按钮 | 0 |
| FAB | 52×52px |
| FAB 与底部 Tab 间距 | 17px |
| FAB 与设备内容右边距 | 22px |
| 页面横向 / 纵向溢出 | 无 / 无 |

390×844、XXXL 字号视口：

- 导航栏仍为 44px；标题中心偏差 -1px。
- FAB 仍为 52×52px，与底部 Tab 间距 17px。
- 最小可见操作目标为 44px。
- 页面无横向或纵向溢出。

## 交互结果

[完整结果 JSON](ios-nav-fab-results.json)：27/27 检查通过。

- FAB 打开 bottom sheet、遮罩显示、`aria-expanded=true`，焦点进入标题。
- 关闭按钮收回 bottom sheet，遮罩隐藏，`aria-expanded=false`。
- 刷新显示共享快照 toast。
- 更多菜单打开并同步 `aria-expanded`。
- 项目从 `Launch Room` 切换到 `Customer Follow-up` 后，导航标题与团队人员同步更新。
- 左滑从日程切换到统计页。
- Console / page runtime exceptions：0。

## 验收 URL

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&v=iosnavfab-final
```

## 证据边界

本轮只修改静态交互 Demo、Demo 说明和证据。未修改生产 SwiftUI。正式实现应使用原生 `NavigationStack`、toolbar trailing items、picker `Menu`、Sheet 与 `TabView`，并在真机复核安全区、动态字体、VoiceOver 和手势仲裁。
