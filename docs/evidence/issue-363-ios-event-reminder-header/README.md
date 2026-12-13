---
slug: /evidence/issue-363-ios-event-reminder-header
title: Issue #363 — iOS Event / Reminder 创建头部证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - iOS
  - Event
  - Reminder
  - Bottom Sheet
  - Liquid Glass
  - Interaction Demo
description: 记录 Issue #363 将 iPhone 新建时间块 Sheet 更新为圆形关闭、Event/Reminder 胶囊分段和圆形勾选主操作的最新版 iOS 设计。
---

# Issue #363 — iOS Event / Reminder 创建头部证据

## 结论

Bottom Sheet 头部已从上一版文字型 `取消 / 标题 / 添加` 更新为最新版 iOS 结构：

- 左侧独立圆形 `X` 关闭按钮。
- 中间胶囊分段：`Event / Reminder`。
- 右侧独立圆形勾选主操作。
- 不再显示可见的大标题。
- 不再显示底部取消/保存栏。
- 标题为空时勾选按钮禁用；输入标题后切换为系统蓝色主操作。
- 切换到 `Reminder` 后更新无障碍标题、分段选中态与主操作标签。
- 表单继续使用 inset grouped rows 和 44pt 控件，打开时不自动聚焦文本输入。

## Before / After

| Before（文字型 Header） | After（Event） | After（Reminder） |
| --- | --- | --- |
| [旧版](before-text-header-sheet-500x900.png) | [Event 亮色](after-event-header-light-500x900.png) | [Reminder 亮色](after-reminder-header-light-500x900.png) |

[Event 深色](after-event-header-dark-500x900.png)

## 实测布局

500×900 视口：

| 项目 | 结果 |
| --- | --- |
| Bottom sheet | 380×651.3px |
| 圆形关闭按钮 | 44×44px |
| Event / Reminder 胶囊 | 250×52px |
| 单个分段按钮 | 119.5×44px |
| 圆形勾选按钮 | 44×44px |
| 可见大标题 | 无，仅保留 1×1px screen-reader 标题 |
| 底部保存栏 | 无 |
| 空标题主操作 | disabled，浅灰圆形 + 灰色勾选 |
| 有效标题主操作 | enabled，系统蓝 `rgb(0,122,255)` + 白色勾选 |
| compact body | 569.3px，`scrollHeight === clientHeight` |
| 页面横向 / 纵向溢出 | 无 / 无 |

390×844、XXXL 字号视口：

- Bottom sheet 348×651.3px，完整位于设备框内。
- Event / Reminder 胶囊 218×52px，单个分段 103.5×44px。
- 最小可见控件仍为 44×44px。
- 时间字段完整可见，无页面溢出。

## 交互结果

[完整结果 JSON](event-reminder-header-results.json)：26/26 检查通过。

- 默认选中 Event；关闭圆钮和勾选圆钮均可点击。
- 空标题时勾选禁用。
- 输入标题后勾选启用并变为系统蓝色。
- 切换 Reminder 后 `aria-selected`、隐藏标题和主操作标签同步更新。
- 点击关闭后 Sheet 与遮罩关闭，FAB 恢复 `aria-expanded=false`。
- 保存后关闭 Sheet 并显示成功 toast。
- Console / page runtime exceptions：0。

## 验收 URL

Event：

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&composer=open
```

Reminder：

```text
?scenario=personalDay&platform=iphone&theme=light&project=Launch%20Room&page=schedule&granularity=day&composer=open&kind=reminder
```

## 证据边界

本轮只修改静态交互 Demo、Demo 说明和证据。未修改生产 SwiftUI。正式实现应映射到原生 Sheet toolbar：圆形 close Button、`Picker`/segmented control、圆形 confirmation Button，并在真机复核动态字体、VoiceOver、键盘避让和 Liquid Glass 采样。
