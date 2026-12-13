---
slug: /evidence/issue-363-iphone-tab-swipe
title: Issue #363 — iPhone 个人计划 Tab 左右滑动证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iPhone
  - Tab Swipe
  - Personal Planner
  - Interaction Demo
  - Accessibility
  - Acceptance
description: 记录 Research #363 的 iPhone 个人计划底部 Tab 左右滑动、方向键切换和嵌套横向滚动保护证据。
---

# Issue #363 — iPhone 个人计划 Tab 左右滑动证据

## 结论

iPhone 个人计划底部 `日程 / 统计 / 详情` 已支持左右滑动切换：

- 在页面内容区域向左滑：日程 → 统计 → 详情
- 向右滑：详情 → 统计 → 日程
- 到达首尾后继续滑动不会越界
- 切换后底部 Tab 的 `aria-selected` 和可见页面同步更新
- 底部 Tab 获得焦点后支持 `←` / `→` 方向键
- 周视图时间轴自身可横向滚动时，优先保留时间轴滚动手势，不误切 Tab
- 从卡片标题等非横向滚动区域滑动时仍可切 Tab

## 手势判定

| 参数 | 值 |
| --- | --- |
| 最小水平位移 | 56px |
| 最大手势时长 | 700ms |
| 水平主导比例 | `abs(dx) >= abs(dy) × 1.25` |
| 纵向滚动 | 不切 Tab |
| 短滑动 | 不切 Tab |
| 横向可滚动子区域 | 子区域优先 |

## Before / After

视觉布局保持不变，变更集中在 Tab 手势：

- [Before：原 Tab 布局](before-iphone-tabs-500x900.png)
- [After：滑动到统计页](after-iphone-swipe-stats-500x900.png)
- [After：滑动到详情页，深色](after-iphone-swipe-detail-dark-500x900.png)

交互结果：[tab-swipe-results.json](tab-swipe-results.json)，19/19 检查通过。

## 验收 URL

```text
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=schedule&granularity=day
```

## 边界

本轮只修改静态交互 Demo、Demo 说明和证据；生产 SwiftUI 应使用原生 `TabView` 分页行为，并用真机验证与内部横向滚动控件的 gesture arbitration。
