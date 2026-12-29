---
slug: /evidence/issue-656-mobile-hig
title: Kshift 移动界面改造与验证
type: evidence
status: review
updated: "2026-12-29"
owner: "@Nea541"
keywords:
  - iOS
  - Apple HIG
  - Dynamic Type
  - macOS
description: 用项目首页、四个工作页面和编辑器的模拟器截图记录移动端重构，并列出实测边界。
---

# Kshift 移动界面改造与验证

[任务 #656](https://github.com/Nea541/Kshift/issues/656) · [界面规范](../../specs/ui.md) · [操作说明](../../release-notes/2026-12-29-mobile-hig.md)

iPhone 用系统标签栏切换四个页面。新建任务移到右上角。编辑时，常用工具贴着键盘，取消和保存留在顶部导航栏。Mac 窄窗沿用同一数据和操作，使用窗口内的工具栏。

## 同一台模拟器上的对比

使用 iPhone 17e 模拟器、iOS 27.0、Xcode 27.3 和 Demo 的 Launch Room。改造前构建自 24982027，与 v0.8.0 的应用代码相同。截图来自真实 SwiftUI 界面，日期按运行时的项目时区显示。看板分别展示初始与切换后的状态。编辑器对比分别为空标题与已输入标题。

| 页面 | Before | After | 观察 |
| --- | --- | --- | --- |
| 项目 | ![旧项目](before/launcher.png) | ![新项目](after/launcher.png) | 去掉重复工作区名与禁用的任务搜索，整行可打开项目 |
| 待办 | ![旧待办](before/todos.png) | ![新待办](after/todos.png) | 分组标题与计数相邻，统一任务行，保留独立的完成按钮 |
| 看板 | ![旧看板](before/board.png) | ![新看板](after/board.png) | 原生分段选择器，切换页面后保留所选状态 |
| 日历 | ![旧日历](before/calendar.png) | ![新日历](after/calendar.png) | 日期范围简写，列和时间轴随文字大小调整 |
| 排期 | ![旧排期](before/schedule.png) | ![新排期](after/schedule.png) | 人员和任务使用分组列表，底栏由系统管理 |
| 新建任务 | ![旧编辑器](before/editor.png) | ![新编辑器](after/editor.png) | 键盘弹出时仍可看到取消、标题和保存 |

## 键盘工具栏迭代

前一轮在键盘上方提供横向滚动按钮。现在常用操作、扩展操作各占同一行，最右端始终可以收起键盘。工作区和项目名称用于核对这条任务的归属，编辑操作不会移动任务。设计参照 Apple [虚拟键盘](https://developer.apple.com/design/human-interface-guidelines/virtual-keyboards)、[工具栏](https://developer.apple.com/design/human-interface-guidelines/toolbars)及[无障碍](https://developer.apple.com/design/human-interface-guidelines/accessibility)指南。

| 输入位置 | 常用 | 更多 |
| --- | --- | --- |
| 标题 | ![标题常用](keyboard/titletools.png) | ![扩展属性](keyboard/moretools.png) |
| 描述 | ![描述常用](keyboard/formattools.png) | ![扩展格式](keyboard/moreformats.png) |

[上一轮编辑器](keyboard/previous.png) · [源码](keyboard/source.png) · [收起键盘后](keyboard/hidden.png) · [辅助功能字号](keyboard/ax-titletools.png)

- testKeyboardToolsKeepDraftAndFollowFocus 检查项目归属、优先级、四组操作的位置和大小、焦点切换、插入待办、切换源码、收起键盘与保存重开。重开后检查任务优先级和描述的 Markdown 源码。
- [Mac 常用栏](ax/editor-ax.json)和[Mac 扩展栏](ax/editor-more-ax.json)均在 402pt 窗口中由外部 AX 检查。两次检查都没有缺失标识、重复标识或其他报错。
- testLargeTextKeyboardTools 检查大字号标题工具栏，打开扩展工具后收键，重新聚焦应回到常用工具。
- 测试以系统键盘的上边缘为界，逐个检查按钮能够点击、同一行排列，命中区域不小于 44×44pt，互不重叠且位于屏幕内。

## 验证方法

在独立工作区构建 Debug，使用同一个模拟器运行 Kshift-iOS-PlannerTests 和 MobileNavigationTests。测试每次从隔离偏好启动，选择 Launch Room。项目和任务交互使用 Demo，不向正式工作区写入数据。

- [大字号日历](after/ax-calendar.png)、[大字号待办](after/ax-todos.png)、[大字号看板](after/ax-board.png)和[深色大字号排期](after/ax-schedule.png) 使用 Accessibility XL。大字号标题下方显示项目名称，日期操作换行，时间列为小时留出空间。
- [编辑已保存任务](after/detail.png)、[搜索](after/search.png)、[切换工作区](after/context.png) 分别展示写入后重新打开、无结果和切换面板。滑动到[排期末尾](after/end.png)后，测试确认最后一行可点击，且下边缘在系统标签栏上方。
- 深色模式复测了[待办](after/dark-todos.png)、[任务编辑](after/dark-editor.png)和[排期末行](after/dark-end.png)。大字号导航和搜索、编辑、上下文切换两组测试均通过。
- Mac Debug App 经 AX 缩至 402pt，屏幕限制下实测 402×734pt。进入项目并逐一切换四个标签，拉宽后恢复 1180pt。外部 AX 检查结果均为 0 个问题、0 个重复、0 个缺失。详见[待办](ax/todos-ax.json)、[日历](ax/calendar-ax.json)、[看板](ax/board-ax.json)、[排期](ax/schedule-ax.json)。
- 本地 Swift 测试使用仓库 mock_server、TLS fixture 和 WorkspaceLauncherVisualTests 输出目录。初次运行默认远端不可达，改用项目自带测试服务后 RustFFIIntegrationTests 成功读取和更新测试数据。
- scripts/test-cli-contract.sh 对照 CLI 与 MCP，输出 CLI contract checks passed。未更改 catalog 或数据合同。

## 本地结果

| 检查 | 结果 |
| --- | --- |
| make swift-test | 452 项，437 通过、15 跳过、0 失败。跳过项需要外部服务、其他视觉夹具目录或性能开关。 |
| Kshift-iOS-PlannerTests | 2 项通过。需要真实服务器和多账户的 Live P0 场景跳过。 |
| MobileNavigationTests | 创建后重新打开、大字号切换、待办无障碍审计、搜索和编辑均已分别验证。 |
| macOS 与 iOS | 两个平台的 Debug 构建均通过。Mac [待办](after/mac-dark-todos.png)、[日历](after/mac-dark-calendar.png)、[看板](after/mac-dark-board.png)和[排期](after/mac-dark-schedule.png)有深色窗口夹具。 |
| 资料与边界 | check-r0.sh、check_capability_catalog.py、check-platform-boundaries.sh、check_reverse_coverage.py、Issue 与 Worktree 关系检查均通过。 |

测试中发现，分组的辅助功能标识会覆盖子输入框，导致任务标题无法被单独定位。取消分组标识后，自动化可以填写、保存并重新打开同一任务。另一次审计报告了文字裁切和两处分组标题对比度问题。调整项目名称布局、允许任务标题完整换行并提高标题对比度后，对比度、文字裁切、元素识别和描述的复测通过。

## 复现

使用项目构建脚本准备对应平台的 FFI，再按以下方式运行。替换 SIMULATOR_ID 为测试用 iPhone 的 UDID。截图保存在 Xcode 测试报告附件中。

```sh
xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
  -destination "id=$SIMULATOR_ID" -derivedDataPath build/DerivedData \
  -parallel-testing-enabled NO -only-testing:Kshift-iOS-PlannerTests \
  -only-testing:Kshift-iOS-PlannerUITests/MobileNavigationTests test
```

## 未覆盖和已知问题

- make check-build-governance 在 v0.8.0 和此分支上都指出四处命令缺少 DerivedData 参数。位置为 docs/evidence/issue-416-rich-text-live-preview/README.md 第 95 行、docs/evidence/project-tabs/README.md 第 75 行、docs/evidence/source-reader/README.md 第 78 行及 scripts/live-ui-mcp-scenario.sh 第 93 行。此次构建都使用 build/DerivedData。
- 未运行完整历史 iOS UI 套件。部分用例定位旧的桌面项目切换器和浮动按钮。实机安全区、真实触控和返回手势、真机键盘、DPR/GPU、生命周期、VoiceOver 人工走查和生产环境同步仍待验收。
- 本页记录 PR 阶段的测试。合并后的 CD 构建和 UX 验收尚未进行。
