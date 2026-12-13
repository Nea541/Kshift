---
slug: /evidence/issue-363-mobile-floating-sheet
title: Issue #363 — iPhone 悬浮导航与 Bottom Sheet 证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iPhone
  - Floating Navigation
  - Bottom Sheet
  - Personal Planner
  - Interaction Demo
  - Acceptance
description: 记录 Research #363 的 iPhone 悬浮导航栏、悬浮底部 Tab、工作区最大化与新建时间块 Bottom Sheet 证据。
---

# Issue #363 — iPhone 悬浮导航与 Bottom Sheet 证据

## 结论

iPhone 个人计划已隐藏整行项目 Tabs 与原主工具栏，改用紧凑悬浮导航：

- 顶部悬浮胶囊：项目选择、刷新、新建、更多菜单
- 第二层悬浮胶囊：矩阵、日 / 周 / 月、上一范围、今天、下一范围
- 底部悬浮胶囊：日程 / 统计 / 详情
- 更多菜单保留人员排期与需求工单入口
- 新建时间块在 iPhone 上改为带遮罩和拖拽手柄的 Bottom Sheet

## Before / After

- [Before：三段堆叠导航](before-iphone-stacked-chrome-500x900.png)
- [After：悬浮导航与最大化工作区](after-iphone-floating-workspace-500x900.png)
- [After：Bottom Sheet 简要模式](after-iphone-bottom-sheet-light-500x900.png)
- [After：Bottom Sheet 详情模式，深色](after-iphone-bottom-sheet-detail-dark-500x900.png)

## 交互验证

[mobile-floating-sheet-results.json](mobile-floating-sheet-results.json)：31/31 检查通过。

| 项目 | 结果 |
| --- | --- |
| Viewport | 390×844 |
| 顶部悬浮导航 | 339×48px |
| 日程控制胶囊 | 339×50px |
| 主工作区高度 | 514px |
| 底部悬浮 Tab | 300×52px |
| Bottom Sheet | 344×532.7px |
| 横向溢出 | 无 |
| Bottom Sheet 遮罩 | 有 |
| 拖拽手柄 | 有 |
| 简要模式内部滚动 | 无 |
| 详情模式内部滚动 | 有 |
| Runtime exception | 0 |

## 验收 URL

```text
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=schedule&granularity=day
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=schedule&granularity=day&composer=open
?scenario=personalDay&platform=iphone&project=Customer%20Follow-up&page=schedule&granularity=day&composer=detail&theme=dark
```

## 边界

本轮只修改静态交互 Demo、Demo 说明和验收证据。生产 SwiftUI 应使用原生 `Toolbar`、`TabView`、`sheet` / `presentationDetents`，并在真机验证键盘、VoiceOver、系统返回手势和 Bottom Sheet 高度档位。
