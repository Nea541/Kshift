---
slug: /evidence/issue-570-hig-toolbar-settings
title: Issue #570 — Apple HIG 胶囊按压态、工具栏收敛与原生 Settings 中心
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - HIG
  - Toolbar
  - Settings
  - Appearance
  - macOS
  - iOS
description: 记录 Issue #570 的按压态修复、规划工具栏收敛、More 设置中心与 Appearance 子页设计、Before/After 截图与自动化验证。
---

# Issue #570 — Apple HIG 胶囊按压态、工具栏收敛与原生 Settings 中心

## 结论

PASS（本地 Swift tests、ToolbarCompositionTests、Settings Visual fixtures、macOS / iOS Debug build 与 R0 检查通过；PR 待用户验收）。本迭代同时包含两组真实产品改动：

1. 修复胶囊工具栏 grouped button 的按压态：从 `RoundedRectangle(cornerRadius: 10)` 改为贴合图标轮廓的 `Capsule` 按压底（44pt 按钮内缩 5pt 后为圆形/胶囊），Accent 按钮同步统一。
2. 收敛规划工具栏：macOS 顶栏只保留全局搜索、`...` overflow 与 `+ 新建任务`；filter 只保留在视图工具栏一处；日期改为无 stepper 的 Popover 日历触发器；week/month 改为原生 segmented；density 收入右侧视图工具组；任务统计降为 secondary 文案并带完整 help/AX 文本；R8 快照状态改为 secondary；搜索 focus ring 降低视觉权重。
3. 按参考图重构 Settings 信息架构：macOS 使用分组 sidebar（工作/配置/其他）+ 默认 `更多` 设置中心；`更多` 用原生 grouped `Form` 行呈现彩色图标 tile、标题、副标题和 trailing chevron；子页带返回 `更多` 的 toolbar 按钮；新增 Appearance 子页（语言、主题模式、强调色、说明 footer、系统文本大小提示），主题/强调色/语言偏好持久化并作用于根视图。原有排期布局、更新、辅助功能、关于页面全部保留。

## Before / After

### 胶囊按压态

- Before：[错误矩形按压阴影](before/kshift-capsule-rectangle-shadow.png)
- After：`KshiftCompactGlassButtonStyle` 与 `KshiftCompactAccentGlassButtonStyle` 的 grouped pressed 背景统一为 `Capsule(style: .continuous)` + `.padding(5)`；`ToolbarCompositionTests.testCapsulePressedStateAndToolbarFilterConvergence` 断言 groupedBody 不再包含 `RoundedRectangle(cornerRadius: 10`。

### 工具栏收敛

- Before：[顶部 filter 与底部 toolbar 重复、日期内嵌 stepper、统计与控件混排](before/kshift-toolbar-duplicate-filter.png)
- After：[最终人员排期工具栏](after/people-schedule-toolbar-light.png)

最终工具栏观测：

- 顶部：搜索、`...`、`+ 新建任务`；无顶部 filter。
- 底部：日期 Popover 触发器（`2026/12/24` + chevron，无 stepper）、`时间轴` presentation 菜单、`周 / 月` 原生 segmented、secondary 统计 `6 项任务 · 3 人`、density / sort / filter / settings 工具组。
- 当动态字体为 Accessibility 或 compact 时，PeopleSchedule 自动回退两行 toolbar；普通 macOS regular 宽度保持单行，避免 `ViewThatFits` 在玻璃容器内产生截断。

### 设置中心与 Appearance

- Before：[旧四分类平铺设置](before/settings-macos-schedule-before.png)、[旧更新页](before/settings-macos-update-before.png)
- After：
  - [更多设置中心（Light）](after/settings-macos-more-light.png)
  - [更多设置中心（Dark）](after/settings-macos-more-dark.png)
  - [Appearance（Light）](after/settings-macos-appearance-light.png)
  - [Appearance（Dark）](after/settings-macos-appearance-dark.png)
  - [Appearance（Accessibility 3）](after/settings-macos-appearance-accessibility3.png)
  - [iPhone compact 设置分类](after/settings-compact-more-light.png)
  - [iPhone compact Appearance](after/settings-compact-appearance-light.png)
  - 保留页面：[排期](after/settings-macos-schedule-light.png)、[更新](after/settings-macos-update-idle-light.png)、[辅助功能](after/settings-macos-accessibility-light.png)、[关于](after/settings-macos-about-light.png)

Settings 实现保持原生 `NavigationSplitView` / `NavigationStack` + `Form(.grouped)`，无自定义玻璃底板、粗描边或大圆角卡片；More 行的彩色 tile 使用原生 `Circle`，避免引入被治理规则禁止的自定义圆角容器。

## 自动化与构建证据

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 完整 Swift tests | Core 355 executed / 17 skipped / 0 failures；Adapter 16 executed / 0 failures | [commands/swift-test.txt](commands/swift-test.txt) |
| `ToolbarCompositionTests` | 35 executed / 0 failures（含新增按压态与 filter 收敛测试） | [commands/swift-test.txt](commands/swift-test.txt) |
| `KshiftUpdateSettingsVisualTests` | 1 test，0 failures，27 张截图 | [commands/visual-settings-tests.txt](commands/visual-settings-tests.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [commands/macos-build.txt](commands/macos-build.txt) |
| iOS Simulator Debug build | `** BUILD SUCCEEDED **` | [commands/ios-build.txt](commands/ios-build.txt) |
| R0 | `R0 checks passed` | [commands/check-r0.txt](commands/check-r0.txt) |
| 真实 Debug App 工具栏截图 | 原生 macOS 窗口采集（3092×1590 @2x），无裁切 | [after/people-schedule-toolbar-light.png](after/people-schedule-toolbar-light.png) |

## 边界与未覆盖

- 未发布新客户端版本、未合并到 main、未替换用户正在运行的 `~/Applications/Kshift.app`。
- 参考图来自用户提供的目标体验；证据只收录 Kshift Before/After，不复制外部 App 素材。
- Pressed 态通过代码结构测试与真实按钮交互路径验证；静态截图不录制动效帧。
