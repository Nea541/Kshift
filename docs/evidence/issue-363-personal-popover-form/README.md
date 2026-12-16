---
slug: /evidence/issue-363-personal-popover-form
title: Issue #363 — 新建时间块 Popover 表单证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - Popover
  - Personal Planner
  - Time Block
  - Interaction Demo
  - Form
  - Acceptance
description: 记录 Research #363 的新建时间块 Popover 表单、简要与详情模式、标签、保存和关闭路径证据。
---

# Issue #363 — 新建时间块 Popover 表单证据

## 结论

`新建时间块`已从全屏模态框改为锚定工具栏按钮的非模态 Popover 表单。

- 无全屏暗色遮罩
- 简要模式完整显示标题、描述、活动类型、紧急度、日期、开始和时长
- 详情模式展开描述区，并提供标签和可见性
- 活动类型与紧急度使用单选按钮组
- 标签支持添加与移除
- 保存后 popover 关闭，时间块进入时间轴、统计和详情
- 点击外部或按 `Esc` 关闭
- 左右滑动 Tab 仍保持可用

## Before / After

- [Before：全屏新建时间块模态框](before-iphone-modal-500x900.png)
- [After：iPhone 简要模式](after-iphone-popover-compact-500x900.png)
- [After：iPhone 详情模式，深色](after-iphone-popover-detail-dark-500x900.png)
- [After：桌面 Popover](after-desktop-popover-1440x1000.png)

## 交互验证

[popover-form-results.json](popover-form-results.json)：29/29 检查通过。

| 项目 | 结果 |
| --- | --- |
| Viewport | 390×844 |
| Popover | 344×521.7px |
| 触发按钮 | 108×44px |
| 锚定位置 | 按钮下方 |
| Device frame 内 | 是 |
| 横向溢出 | 无 |
| 简要模式内部滚动 | 无 |
| Runtime exception | 0 |
| 保存结果 | 新时间块及备注、标签、活动类型进入详情 |

## 验收 URL

```text
?scenario=personalDay&platform=iphone&project=Launch%20Room&page=schedule&granularity=day&composer=open
?scenario=personalDay&platform=iphone&project=Customer%20Follow-up&page=schedule&granularity=day&composer=detail&theme=dark
```

## 边界

本轮只修改静态交互 Demo、Demo 说明和验收证据。生产 SwiftUI 应使用原生 Popover / Sheet、`TextField`、`TextEditor`、Picker 和焦点恢复，并进行真机键盘与 VoiceOver 验证。
