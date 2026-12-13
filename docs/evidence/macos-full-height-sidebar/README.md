---
slug: /evidence/macos-full-height-sidebar
title: macOS Full-Height Navigation Sidebar 本地 App 证据
type: report
status: review
updated: "2026-12-13"
keywords:
  - macOS
  - Full-Height Navigation Sidebar
  - SwiftUI
  - traffic lights
  - navigation
description: 记录 Issue #385 将 Full-Height Navigation Sidebar 规范落地到本地 macOS SwiftUI App 的实现、真实截图、交互结果和无障碍审计。
---

# macOS Full-Height Navigation Sidebar 本地 App 证据

## 触发原因

Issue #385：把交互 Demo 的 Full-Height Navigation Sidebar 规范落地到本地 macOS App。实现只调整 regular macOS 窗口外壳和侧边栏，不修改业务数据、capability、协议或服务端。

## Before / After

- Before：[before-light.png](before-light.png)。来自 `85cd2ac` 的兼容实现，侧边栏从系统标题栏下方开始，Project Tabs 单独占一行。
- After：[after-window-light.png](after-window-light.png)、[after-window-dark.png](after-window-dark.png)。

核心差异：

- regular macOS 改为全高侧边栏，窗口顶边到底边连续。
- traffic lights 与唯一 sidebar toggle 位于侧边栏顶部同一水平线。
- Project Tabs 从右侧工作区边界开始，不再覆盖侧边栏列。
- 侧边栏内部形成 ProjectSwitcher → 固定导航 → 当前团队 → 收藏 → 快照 → personal profile row。
- 同层导航条目共用图标列、标签起点和左内边距；选中态为无描边半透明浅灰胶囊，未选中态无胶囊。
- 折叠后工作区扩展到右边界，toggle 和 Project Tabs 保持可用。
- Board 与 Work List 不再叠加重复的 Planner 大标题和二级全局工具栏；各自使用一条内容工具区。

## 截图

| 场景 | 文件 | 结果 |
| --- | --- | --- |
| Before Light | [before-light.png](before-light.png) | 侧边栏位于标题栏下方，Project Tabs 独立满宽行 |
| After Light | [after-window-light.png](after-window-light.png) | 全高侧边栏、顶部窗口控制、右侧 Project Tabs |
| After Dark | [after-window-dark.png](after-window-dark.png) | Dark Mode 下选中态、分隔和底部 profile 可辨认 |
| Collapsed | [after-light-collapsed.png](after-light-collapsed.png) | 右侧工作区扩展到全宽，toggle 与原位 Project Tabs 保留 |
| Board | [after-board-light.png](after-board-light.png) | Board 只有一条内容工具栏，无重复 Planner 标题栏 |
| Accessibility 大字号 | [after-accessibility3.png](after-accessibility3.png) | 侧边栏、Project Tabs、搜索和导航无重叠、无裁切 |

窗口捕获为当前 macOS Retina 窗口的 `2560×1600` 像素 PNG。`window-capture-metrics-light.json` 和 `window-capture-metrics-dark.json` 记录本地 App 已加载并完成窗口截图。屏幕截图来自实际 Debug App；详细 AX 结果见 [accessibility-audit.json](accessibility-audit.json)。

## 实际交互结果

- `收起侧边栏`：侧边栏移除，内容扩展到全宽，唯一 toggle 保持原位。
- `展开侧边栏`：恢复全高侧边栏和固定导航，Project Tabs 回到工作区边界。
- ProjectSwitcher：打开原生项目 Popover；已有项目、创建项目和 GitHub 导入入口保持可用。
- 搜索：输入 `Ship` 后任务总数 `6 → 1`，清除后恢复 `6`。
- 项目审计：侧边栏收藏入口打开项目审计 Sheet。
- Board：侧边栏切换后只保留一条内容工具栏；日期导航、搜索、筛选、刷新和新建保持可用。
- Work List：全局重复工具栏隐藏，保留 Work List 自己的紧凑工具区。
- 侧边栏导航：人员排期、工作列表、看板、日历、表格均可直接切换；选中项和内容视图同步。
- AX 审计：307 个元素、43 个交互元素、0 issues、缺少标识符 0。

结构化结果见 [interaction-results.json](interaction-results.json)。

## 实际命令与结果

```text
swift build --target KshiftUI
PASS

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test
PASS

xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug -destination 'platform=macOS' -derivedDataPath "$PWD/build/DerivedData" build
PASS — BUILD SUCCEEDED

swift scripts/audit-macos-accessibility.swift <pid> accessibility-audit.json
PASS — 0 issues

./scripts/check-r0.sh
python3 scripts/check_capability_catalog.py
./scripts/check-platform-boundaries.sh
python3 scripts/check_reverse_coverage.py
python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 385
PASS
```

环境：Apple M1 Max、64 GB、macOS 27.0.1 (26A434)、arm64、Kshift Debug App。

## 未覆盖

- iOS compact 导航：本 Issue 未改版；共享 `SidebarView` 保留原实现，iPad regular 行为不变。
- 真机 VoiceOver 人工朗读验收：未运行；本轮只运行 external AX tree audit 和大字号截图。
- 真实用户视觉终验：等待 Issue owner。
