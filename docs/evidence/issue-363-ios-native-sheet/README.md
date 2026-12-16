---
slug: /evidence/issue-363-ios-native-sheet
title: Issue #363 — iOS 原生 Bottom Sheet 表单证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iOS
  - Bottom Sheet
  - NavigationStack
  - Form
  - Accessibility
  - Interaction Demo
description: 记录 Issue #363 将 iPhone 新建时间块表单改为导航式 bottom sheet、grouped form、44pt 控件与标题校验的视觉和交互证据。
---

# Issue #363 — iOS 原生 Bottom Sheet 表单证据

## 结论

New 时间块表单已从 Web 式长表单改为 iOS 导航式 bottom sheet：

- Header 使用 `取消 / 新建时间块 / 添加`，取消和添加各 44×44pt。
- 标题为空时“添加”禁用；输入有效标题后切换为系统蓝色主操作。
- 移除底部取消/保存栏和右上角冗余关闭按钮。
- 内容改为 inset grouped form：标题/描述、活动类型/紧急度、日期/开始/时长分别成组。
- 活动类型使用系统胶囊选择，紧急度使用三等分 segmented control。
- 日期、开始和时长使用原生 input/select，16px 字号避免 iOS Safari 聚焦缩放。
- Sheet 打开时焦点落在 dialog 容器，不自动聚焦文本输入，避免浏览器式蓝色输入框描边。
- “详情”模式追加标签与可见性，并允许 body 独立滚动。

## Before / After

| Before（Web 式表单） | After（亮色） | After（深色） |
| --- | --- | --- |
| [旧版](before-web-form-sheet-500x900.png) | [新版亮色](after-native-sheet-light-500x900.png) | [新版深色](after-native-sheet-dark-500x900.png) |

[详情模式](after-native-sheet-detail-light-500x900.png)

## 实测布局

500×900 视口：

| 项目 | 结果 |
| --- | --- |
| Bottom sheet | 380×661.5px，距离底部 6px |
| Header | 取消 / 标题 / 添加三段布局 |
| 取消与添加 | 各 44px 高，宽度不少于 44px |
| 底部保存栏 | 已移除 |
| 关闭 X 按钮 | 已移除 |
| 简要 / 详情 | 各 44px 高 segmented control |
| 标题 / 描述输入 | 44px 高 |
| 活动类型按钮 | 5 × 44px 高 |
| 紧急度按钮 | 3 × 44px 高 |
| 日期 / 开始 / 时长 | 各 44px 高 |
| 最小可见控件 | 44×44px |
| compact body 溢出 | 无，`scrollHeight === clientHeight` |
| 页面横向 / 纵向溢出 | 无 / 无 |

390×844、XXXL 字号视口：

- Bottom sheet 348×697.3px，位于设备框内。
- compact body 为 626.3px，与 `scrollHeight` 相等，时间字段完整可见。
- 最小可见控件为 44×44px。
- 页面无横向或纵向溢出。
- 详情模式 body 为 966px scrollHeight / 632px clientHeight，独立滚动。

## 交互结果

[完整结果 JSON](native-sheet-results.json)：28/28 检查通过。

- Sheet 打开后 dialog 获得焦点，文本输入不显示浏览器式蓝色描边。
- 空标题时“添加”禁用；输入标题后启用。
- 活动类型、紧急度、日期、开始和时长均可选择。
- “详情”切换后显示标签和可见性。
- 点击“添加”保存后 Sheet 与遮罩关闭，并显示成功 toast。
- 重新打开后恢复 compact 模式、空标题和禁用添加按钮。
- 点击“取消”关闭 Sheet，并恢复 FAB 的 `aria-expanded=false`。
- Console / page runtime exceptions：0。

## 验收 URL

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&composer=open
```

详情模式：

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&composer=detail
```

## 证据边界

本轮只修改静态交互 Demo、Demo 说明和证据。未修改生产 SwiftUI。正式实现应使用原生 `NavigationStack` toolbar、Form/Grouped List、DatePicker、Picker、Menu、Sheet 和系统 Material，并在真机复核键盘避让、动态字体、VoiceOver、拖拽关闭与焦点恢复。
