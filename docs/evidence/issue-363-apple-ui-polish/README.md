---
slug: /evidence/issue-363-apple-ui-polish
title: Issue #363 — Apple SwiftUI macOS 与 iOS 视觉收敛证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - Apple Design
  - SwiftUI
  - macOS UI Kit
  - iOS UI Kit
  - SF Symbols
  - Interaction Demo
  - Acceptance
description: 记录 Research #363 的系统语义色、SF Symbols 风格图标、macOS 侧栏与工具栏、iOS 悬浮导航和 Bottom Sheet 视觉收敛证据。
---

# Issue #363 — Apple SwiftUI macOS 与 iOS 视觉收敛证据

## 结论

本轮将 Demo 的视觉语言从自定义 Web dashboard 收敛到 Apple 平台语义：

- 使用 system blue / system grouped background / 系统状态色
- 侧栏和导航图标统一为 SF Symbols 风格线性 SVG
- 侧栏标题取消 uppercase 与大字距，改为 macOS 原生层级
- 项目徽标改为低强调 accent-soft 样式
- macOS 工具栏与浮层使用系统材质、细边框和克制阴影
- 交互控件统一 hover / focus / pressed 反馈
- iOS 顶部两层导航和底部 Tab 使用紧凑悬浮胶囊与 Liquid Glass 风格材质
- iOS 表单控件与导航触控目标保持至少 44pt
- Bottom Sheet 支持向下拖动关闭，短拖动自动回弹

## Before / After

- [Before：macOS 个人计划](before-macos-personal-1440x1000.png)
- [After：macOS 个人计划亮色](after-macos-personal-1440x1000.png)
- [After：macOS 个人计划深色](after-macos-personal-dark-1440x1000.png)
- [Before：iOS 个人计划](before-ios-personal-500x900.png)
- [After：iOS 个人计划](after-ios-personal-500x900.png)
- [Before：iOS Bottom Sheet](before-ios-bottom-sheet-light-500x900.png)
- [After：iOS Bottom Sheet 亮色](after-ios-bottom-sheet-light-500x900.png)
- [After：iOS Bottom Sheet 深色](after-ios-bottom-sheet-dark-500x900.png)

## 验证结果

[apple-ui-polish-results.json](apple-ui-polish-results.json)：37/37 检查通过。

### macOS

- 侧栏宽度：226px
- 主工具栏高度：48px
- 侧栏与浮动层材质：backdrop blur
- 项目徽标：accent-soft，非高饱和大色块
- 侧栏图标：统一 1.55px stroke SVG
- Desktop Popover：锚定 `新建时间块`，无 scrim，位于 Device frame 内
- Popover 圆角：≥14px
- 横向溢出：无
- Runtime exception：0

### iOS

- Viewport：390×844
- 顶部悬浮导航：339×52px
- 日程控制胶囊：339×50px
- 主工作区：510px
- 底部悬浮 Tab：300×52px
- Bottom Sheet：344×569.4px
- 触控目标：导航、Tab、输入和选择控件均 ≥44pt
- 短距离下拉：回弹
- 长距离下拉：关闭并清除 scrim
- 横向溢出：无
- Runtime exception：0

## 视觉规则

- 系统强调色：`#007aff`
- grouped background：`#f2f2f7`
- 图标：SF Symbols 风格线性 SVG，1.5–1.6 stroke
- macOS：native sidebar hierarchy + compact toolbar + anchored popover
- iOS：floating navigation glass + floating tab bar + presentation sheet

## 边界

本轮仅修改静态交互 Demo、Demo 说明和证据。生产 SwiftUI 应使用系统 `NavigationStack` / `Toolbar` / `TabView` / `sheet` / `presentationDetents` / SF Symbols，并在真机检查动态字体、VoiceOver、键盘、系统返回手势和 Liquid Glass 系统实现。
