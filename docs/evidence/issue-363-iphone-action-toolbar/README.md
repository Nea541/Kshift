---
slug: /evidence/issue-363-iphone-action-toolbar
title: Issue #363 — iPhone 个人计划交互工具栏证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iPhone
  - Action Toolbar
  - Personal Planner
  - Interaction Demo
  - Modal
  - Acceptance
description: 记录 Research #363 的 iPhone 个人计划交互工具栏、刷新反馈、新建时间块弹窗、矩阵筛选浮层和滑动切页并存证据。
---

# Issue #363 — iPhone 个人计划交互工具栏证据

## 结论

iPhone 个人计划顶部现在完整显示可操作工具栏：

- 业务对象下拉
- `排期`视图入口
- 刷新
- `新建时间块`
- 后续工具行中的矩阵筛选、日 / 周 / 月和时间导航

交互界面均已接通：

- `排期`保持个人时间块视图
- 刷新显示共享快照反馈
- `新建时间块`打开可编辑的独立弹窗
- 矩阵按钮打开类型 × 紧急度筛选浮层
- 左右滑动仍可在日程 / 统计 / 详情之间切换

## Before / After

- [Before：iPhone 工具栏不完整](before-iphone-action-toolbar-500x900.png)
- [After：iPhone 亮色工具栏](after-iphone-action-toolbar-500x900.png)
- [After：iPhone 深色工具栏](after-iphone-action-toolbar-dark-500x900.png)

## 交互验证

[action-toolbar-results.json](action-toolbar-results.json)：15/15 检查通过。

| 项目 | 结果 |
| --- | --- |
| Viewport | 390×844 |
| 工具栏 | 339×44 |
| 业务对象下拉宽 | 131px |
| 新建按钮宽 | 108px |
| 横向溢出 | 无 |
| Runtime exception | 0 |
| 新建弹窗 | 可见且含可编辑标题 |
| 矩阵浮层 | 可见且含筛选矩阵 |
| 左右滑动 | 仍可切换到统计页 |

## 验收 URL

```text
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=schedule&granularity=day
```

## 边界

本轮只修改静态交互 Demo、Demo 说明和证据。生产 SwiftUI 需使用原生 `Menu`、`Button`、`Sheet` 和 `TabView`，并以真机验证触控、焦点和横向手势仲裁。
