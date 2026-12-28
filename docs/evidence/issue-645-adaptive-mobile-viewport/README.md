---
slug: /evidence/issue-645-adaptive-mobile-viewport
title: Issue #645 — macOS 桌面缩窗移动到标准移动视口
type: evidence
status: review
updated: "2026-12-28"
owner: "@wyz541"
keywords:
  - Adaptive Layout
  - Responsive
  - macOS
  - Mobile Viewport
  - HIG
  - State Preservation
description: 桌面窗口收缩到 768pt 以下时锁定 402pt 标准移动视口并切换移动端壳层；保留路由、草稿与滚动锚点，避免桌面平台假设与重复工具栏。
---

# Issue #645 — macOS 桌面缩窗移动到标准移动视口

## 结论

PASS（模型、源码合同、全量 Swift tests、视觉夹具、macOS / iOS Debug build、R0、真实 macOS 窗口走查与外部 AX audit 均已通过；等待 PR 合并、用户 UX 终验与清理批准）。

本次交付将 macOS 桌面 App 变成可验收移动端布局的宿主：

- 以容器宽度为唯一窗口布局输入：初始 desktop；`≤768pt` 进入 mobile；`≥800pt` 回到 desktop；`769...799pt` 保持当前模式（滞回）。iOS 系统 compact trait 继续优先保持 mobile，避免 iPhone 横屏被误判成桌面。
- mobile 模式锁到标准 `402×874pt` 逻辑视口；窗口高度不足时按 `NSScreen.visibleFrame` clamp。mobile 最小宽度为 `402pt`，桌面模式恢复上次合法桌面内容尺寸（无记录时回退 `1180×800pt`）。
- 只替换壳层/layout mapping，不重建 `WorkspaceModel` / `AppModel` / `ProjectTabSession` / `WorkListSession`。`WorkspaceTabContentView` 以 `.id(tab.id)` 保留 Tab 身份，设置页在 mobile/desktop 间同步 `selection` 与 `compactPath`，跨模式保持当前设置路由。
- 移除 macOS `940pt` 硬最小宽度；在桌面主壳层中始终保持 `NavigationStack + PlannerView` 树挂载，仅在 desktop 模式下叠加全高 sidebar / titlebar chrome；mobile 直接呈现同一个 detail 内容。
- 收敛移动端顶栏：Workspace/Project Switcher、搜索 Popover、视图 Popover 与单行紧凑工具栏分组；移除重复系统窗口 toolbar，隐藏 mobile 的 SummaryStrip，将排序、刷新、审计、交付链路放入 Overflow；补齐 compact 设置齿轮、44pt 触控目标与显式操作入口。
- 补齐共享组件容器驱动：Project Launcher 在 macOS mobile 使用 compact launcher；Settings/Workspace Management 使用 NavigationStack/单列；TaskCard、TaskEditor、WorkListView、PeopleSchedule、CalendarTimeline 不再因 `platform == .macOS` 留在 pointer/桌面分支；日历 compact 不再自动把已可见选中日居中导致时辰标签被裁切。

## Before / After

### Before — 桌面缩窗不可用与第一版移动移动端密度

- main 的 `KshiftMacOSApp` 使用 `.frame(minWidth: 940, minHeight: 620)`，窗口无法缩到 `≤768pt`，无法在桌面 App 内验收移动端壳层。
- 第一版把 compact 布局直接接到缩窗后，mobile 顶栏仍堆叠 5 层控制与 SummaryStrip，信息密度差；见 [before-mobile-pass1-402.png](screenshots/before-mobile-pass1-402.png)。

### After — 真实 macOS App

- 桌面宽窗（1180）：[real-desktop-board-1180.png](screenshots/real-desktop-board-1180.png)
- 约 768 临界进入 mobile 后的 402 标准视口看板：[real-mobile-board-402.png](screenshots/real-mobile-board-402.png)
- mobile 项目启动器：[real-mobile-launcher-402.png](screenshots/real-mobile-launcher-402.png)
- mobile 工作列表：[real-mobile-worklist-402.png](screenshots/real-mobile-worklist-402.png)
- mobile 日历（完整时辰 gutter）：[real-mobile-calendar-402.png](screenshots/real-mobile-calendar-402.png)
- mobile 人员排期：[real-mobile-people-schedule-402.png](screenshots/real-mobile-people-schedule-402.png)
- mobile 设置根页：[real-mobile-settings-402.png](screenshots/real-mobile-settings-402.png)
- mobile 设置「更新」子页：[real-mobile-settings-updates-402.png](screenshots/real-mobile-settings-updates-402.png)
- mobile 管理工作区：[real-mobile-workspace-management-402.png](screenshots/real-mobile-workspace-management-402.png)
- 移动端首版对照：[after-mobile-402.png](screenshots/after-mobile-402.png)

### After — 视觉夹具（Light / Dark / Accessibility 3）

- [1180 Light](screenshots/visual-1180-light.png)
- [768 Light](screenshots/visual-768-light.png)
- [402 Light](screenshots/visual-402-light.png)
- [402 Dark](screenshots/visual-402-dark.png)
- [402 Accessibility 3](screenshots/visual-402-accessibility3.png)
- [800 回桌面 Light](screenshots/visual-800-light.png)
- [402 Settings](screenshots/visual-402-settings.png)
- [402 Work List](screenshots/visual-402-worklist.png)
- [402 Calendar](screenshots/visual-402-calendar.png)
- [402 People Schedule](screenshots/visual-402-people-schedule.png)

## 实现摘要

- `Sources/KshiftPresentation/Platform/KshiftAdaptiveLayout.swift`
  - 新增 `KshiftAdaptiveLayoutMode`、`KshiftAdaptiveLayoutState`、`KshiftAdaptiveViewportMetrics` 与 transition contract。
  - `768/800` 滞回、`402×874` 标准移动视口、系统 compact trait 覆盖与视口高度 clamp。
- `Sources/KshiftUI/KshiftRootView.swift`
  - `GeometryReader` 读取容器宽度，派生 effective `horizontalSizeClass` 与 `kshiftAdaptiveLayoutMode`，暴露唯一 `adaptive-shell-desktop/mobile` 根标识。
  - 业务模型与 Tab 会话保持身份；`WorkspaceTabContentView` 加 `.id(tab.id)`；不引入 `.id(layoutMode)`。
  - macOS 始终用 `MacWorkspaceShell` / `MacWorkspaceLauncherShell` 承载 detail，壳层仅在 desktop 叠加 chrome；mobile 不自建第二套内容树。
- `Sources/KshiftAppKitAdapter/AppKitResponsiveWindowCoordinator.swift`、`Apps/KshiftMacOS/KshiftMacOSApp.swift`
  - 移除 940pt 固定最小宽度；接入 coordinator 回调与 window accessor。
  - 进入 mobile 同步切到标准移动视口并锁定最小宽度 402；退出 mobile 恢复上一次合法桌面尺寸，不设置永久 maxWidth。
  - `KSHIFT_ADAPTIVE_WINDOW_TRACE=1` 提供 Debug 窗口尺寸/模式 trace，用于真实 App 证据。
- `Sources/KshiftUI/Workspace/MacWorkspaceShell.swift`、`ProjectTabBar.swift`、`ProjectLauncherView.swift`
  - 桌面 sidebar/titlebar 改为 overlay chrome；mobile 隐藏桌面侧栏与标题栏，保留同一 detail 树。
  - Project Launcher 在 mobile 使用 compact 流；Tab Bar 在 compact 使用 44pt 新 Tab/关闭热区，并增加设置入口。
- `Sources/KshiftUI/PlannerView.swift`、`CalendarTimelineView.swift`、`TaskCard.swift`、`TaskEditorView.swift`、`WorkList/WorkListView.swift`、`PeopleSchedule/PeopleScheduleView.swift`、`Settings/KshiftAppSettingsView.swift`、`Workspace/WorkspaceManagementView.swift`、`Workspace/WorkspaceSwitcherView.swift`
  - 移动端顶栏收敛为单行 switcher + 搜索/视图 Popover + 单行紧凑工具条；视图切换改为显式 Popover，不产生重复 AXMenuButton。
  - compact 隐藏 SummaryStrip、显示显式搜索与设置入口、Overflow 收纳排序/刷新/审计/交付链路；Settings/Launcher/Management 使用容器约束而非 `platform == .macOS` 猜测。
  - 日历 compact 不再自动居中已可见日，固定 gutter 的 `22:00` / `23:00` 等时辰标签保持完整可读。
- `docs/specs/ui.md`
  - 新增 `UI-REU-008`–`UI-REU-013`、`QA-UI-042`；明确容器响应式、窗口锁定、状态保留、布局/交互映射与真机验收边界。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 全量 Swift tests | Core 420（25 skipped，0 failures） + FFI 5 + AdapterBoundary 21（0 failures） | [swift-test-summary.txt](logs/swift-test-summary.txt) |
| 视觉夹具 | `WorkspaceLauncherVisualTests/testAdaptiveDesktopToMobileViewportRendersAcrossBreakpointsAndThemes` 1/1，10 张 PNG | [visual-fixture.log](logs/visual-fixture.txt)、[screenshots](screenshots/) |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ...` exit 0 | [macos-build.log](logs/macos-build.txt) |
| iOS Debug build | `xcodebuild ... -scheme Kshift-iOS ...` exit 0 | [ios-build.log](logs/ios-build.txt) |
| R0 | `R0 checks passed`，exit 0 | [r0-summary.txt](logs/r0-summary.txt) |
| 真实窗口 trace | 启动 mobile 402x702 → desktop 1180x718；desktop 790 保持 desktop；768 进入 mobile 并 snap 402x702；settings mobile 768 snap 402；800 回 desktop 恢复 1180；settings 路由保持「更新」 | [window-trace.txt](logs/window-trace.txt)、[window-trace-settings.txt](logs/window-trace-settings.txt) |
| 外部 AX audit（mobile board） | 280 elements / 34 interactive / **0 issue / 0 duplicate / 0 missing** | [mobile-board-ax.json](ax/mobile-board-ax.json) |
| 外部 AX audit（desktop board） | 291 elements / 34 interactive / **0 issue / 0 duplicate / 0 missing** | [desktop-board-ax.json](ax/desktop-board-ax.json) |
| 路由与草稿契约 | `KshiftAdaptiveLayoutTests` 覆盖 768/769-799/800 与系统 compact override；`WorkspaceModelTests` 覆盖 Tab/Model 身份、搜索文本与 `editorDraft` 跨模式不被替换；Settings `selection`/`compactPath` 在真实 App 中保持「更新」 | [KshiftAdaptiveLayoutTests.swift](../../../Tests/KshiftCoreTests/KshiftAdaptiveLayoutTests.swift)、[WorkspaceModelTests.swift](../../../Tests/KshiftCoreTests/WorkspaceModelTests.swift) |
| 关系审计 | Feature #644、Task #645、Acceptance #646 原生父子与 blocked_by 通过 | 见 PR / Issue 记录 |

## 验证命令

```bash
env -u KSHIFT_ENDPOINT -u KSHIFT_TOKEN -u KSHIFT_CA_PATH \
  -u KSHIFT_ACTOR_ID -u KSHIFT_DEMO_MODE -u KSHIFT_INITIAL_VIEW_MODE \
  KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test

KSHIFT_LAUNCHER_VISUAL_DIR="/tmp/k645-evidence/visual" \
KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" \
swift test --filter WorkspaceLauncherVisualTests/testAdaptiveDesktopToMobileViewportRendersAcrossBreakpointsAndThemes

./scripts/check-r0.sh
```

真实 App 使用 `KSHIFT_ADAPTIVE_WINDOW_TRACE=1` 启动 Debug App，并用外部 AX size setter 按 `1180 → 790 → 768 → 800` 走查；窗口坐标、尺寸与模式事件见 [window-trace.txt](logs/window-trace.txt) 与 [window-trace-settings.txt](logs/window-trace-settings.txt)。

## 验收边界与未覆盖

已由桌面缩窗覆盖：断点与滞回、标准移动视口与窗口锁定、导航/工具栏折叠、文本换行、组件溢出、跨模式路由/Tab/草稿/滚动契约、Light/Dark/Accessibility 3 视觉夹具、外部 AX audit。

**未运行 / 必须真机验证**（不得以桌面缩窗替代）：

- iOS 真机安全区（刘海 / Home 条）与圆角避让。
- 真机软键盘弹出、输入遮挡与键盘避让。
- 真实触控手势、边缘返回与系统分享/权限弹窗。
- 真机 DPR / GPU 合成路径与性能。
- iOS 后台 / 弱网 / App Lifecycle。

本次未运行真机 iOS 验收，也未发布或替换 `/Users/wyz/Applications/Kshift.app`；当前证据仅覆盖 macOS Debug App 与 iOS Simulator Debug build。

## Worktree

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-645-adaptive-mobile-viewport`
- Branch：`issue/645-adaptive-mobile-viewport`
- Base：`origin/main` `fcf958ee7818eeb8533763a9ff54c737a17b24af`
