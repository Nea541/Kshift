---
slug: /evidence/issue-469-single-workspace-switcher
title: Issue #469 — macOS Full-Height Sidebar single Workspace Switcher
type: evidence
status: review
updated: "2026-12-18"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Workspace
  - Project Tabs
  - Apple HIG
  - Accessibility
description: 记录移除 macOS Full-Height Sidebar 中重复 ProjectSwitcher、保留唯一 Workspace Switcher 的真实 App Before/After、AX 与跨平台回归证据。
---

# Issue #469 — macOS Full-Height Sidebar single Workspace Switcher

## 结论

PASS（本地实现与视觉验收）。macOS Regular Full-Height Sidebar 顶部现仅保留唯一的 `WorkspaceSwitcher`；原先堆叠在其下的同形 `ProjectSwitcher` 已移除。项目切换继续由右侧 workspace titlebar 的 `ProjectTabBar`、已有项目 Tab 与 `+` 新建 Tab 项目启动器承担。

## 问题与根因

修复前，`MacFullHeightSidebarView` 在同一列中依次渲染：

1. `WorkspaceSwitcherButton(style: .macSidebar)` — `个人空间 个人 · 所有者`
2. `ProjectSwitcherButton(style: .macSidebar)` — `Launch Room`

两行都使用色点 + 名称 + 上下 chevron，且紧邻堆叠；用户无法从视觉语义判断第二行是项目，因而看起来像同时打开了两个工作空间。与此同时，右侧 titlebar 已经显示 `project-tabs`，所以第二行同时也是重复项目入口。

## 实现摘要

- `MacFullHeightSidebarView` 顶部只渲染一个 `WorkspaceSwitcherButton`，不再接收或展示项目切换器。
- 移除未再使用的 `ProjectSwitcherStyle.macSidebar` 及其 help modifier；iOS/iPad regular Sidebar 与 compact 项目标题继续保留各自 ProjectSwitcher。
- `MacWorkspaceShell` 不再向 Sidebar 传递已选项目；右侧 `ProjectTabBar(presentation: .windowTitle)` 保持项目 Tab、当前项目和 `+` 启动器。
- `docs/specs/ui.md` 更新 `UI-WS-004`、`UI-WS-009`、`UI-WS-010`、`UI-WS-012`、`QA-UI-015`：Workspace 是唯一顶层工作区入口，项目由 Project Tabs 承担。
- 更新 `capabilities/ui-map.v1.json` 中 `swiftui.project.list` 的 surface 描述，移除已不存在的 compact macOS Sidebar ProjectSwitcher 投影说明。
- 更新结构测试，明确断言 macOS Full-Height Sidebar 不含 `ProjectSwitcherButton`，同时保留 Workspace Switcher、Project Tabs、新建 Tab 与 iOS/iPad ProjectSwitcher 回归断言。

## Before / After

| Before | After |
| --- | --- |
| ![Before](before/macos-sidebar-duplicate-switchers-dark-1142.png) | ![After dark](after-macos-sidebar-single-workspace-dark-1142.png) |

- 两组截图均在真实 macOS Kshift Dev App 中采集，窗口 AX 宽度 `1142pt`（AX 实际 `1142 × 751`），dark 强制配色。
- Before AX：`workspace-switcher = 1`、`project-switcher = 1`、`project-tabs = 1`。
- After AX：`workspace-switcher = 1`、`project-switcher = 0`、`project-tabs = 1`、`new-project-tab = 1`。

### After — Light / Dark / Accessibility 3（1142pt）

| Light | Accessibility 3 |
| --- | --- |
| ![After light](after-macos-sidebar-single-workspace-light-1142.png) | ![After accessibility 3](after-macos-sidebar-single-workspace-accessibility3-1142.png) |

- `after-macos-sidebar-single-workspace-dark-1142.png` 与上方 After 图相同，窗口 AX 实际 `1142 × 751`，`screencapture` PNG `2508 × 1726`。
- Light / Accessibility 3 均经同一窗口尺寸采集；Accessibility 3 使用 `KSHIFT_FORCE_DYNAMIC_TYPE=accessibility3`。
- 采集元数据保存在对应 `*-1142.json` 文件。
- AX 观察文本：`before/macos-sidebar-ax-1142.txt`、`after-macos-sidebar-ax-1142.txt`、`after-macos-sidebar-ax-accessibility3-1142.txt`。

## 功能验证

真实 macOS Demo App（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`）：

- `WorkspaceSwitcher` 菜单可打开，包含个人空间固定置顶、团队工作区、新建工作区…、管理工作区…。
- 从个人空间切换到 `Launch Team` 后，当前 Workspace、项目 Tab（`Roadmap`）与工作区上下文原子更新，无残留旧项目。
- 切回个人空间后，项目 Tab 恢复为 `Launch Room`。
- 项目 Tab 与 `new-project-tab` 在右侧 titlebar 可达；Sidebar 内不再出现 `project-switcher`。

## 执行检查

| 检查 | 实际结果 |
| --- | --- |
| `KSHIFT_FFI_PATH=... swift test --filter 'WorkspaceSwiftUISourceTests\|ToolbarCompositionTests'` | PASS — 22 tests, 0 failures（WorkspaceSwiftUISourceTests 6 + ToolbarCompositionTests 16） |
| `make swift-test` | PASS — KshiftCore 257 tests, 13 skipped, 0 failures；KshiftAdapterBoundary 6 tests, 0 failures；Swift Testing 7 tests, 0 failures |
| `make mac-build` | PASS — `** BUILD SUCCEEDED **`（Xcode Debug，`build/DerivedData`） |
| `make ios-build` | PASS — `** BUILD SUCCEEDED **`（iPhone 18 Pro Simulator Debug，`build/DerivedData`） |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed`（Markdown 248、JSON 18、Spec 8、646 unique rule IDs、UI/Platform/Reverse coverage 全部通过） |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities, 54 RPCs；catalog snapshot `capabilities/catalog.v1.json @ ab4446881b98c4e5713e80cfaffdd56c70e14ccb4874ed59394bef1bcdbb9bee` |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms, 79 mappings, 15 exceptions |
| `./scripts/check-platform-boundaries.sh` | PASS — 19 classified surfaces, 4 adapter utilities, 15 UI exceptions |

## 证据边界（未运行）

- iOS 模拟器全量 UI 测试未运行：本变更仅收敛 Regular macOS Full-Height Sidebar；iOS SwiftUI 代码已通过 `make ios-build` 编译，iOS/iPad ProjectSwitcher 保留通过结构测试断言。
- 物理设备 VoiceOver 人工朗读与 Increase Contrast 人工检查未运行：已用真实 macOS Accessibility 树核对 `workspace-switcher` 唯一、`project-switcher` 为 0、Project Tabs 可达。
- GitHub CI 尚未运行（PR 后将由 CI 自动执行）。
