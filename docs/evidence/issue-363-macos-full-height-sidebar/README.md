---
slug: /evidence/issue-363-macos-full-height-sidebar
title: Issue #363 — macOS 全高导航侧边栏证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - macOS
  - Full-Height Sidebar
  - Navigation
  - Window Controls
  - Interaction Demo
description: 记录 Issue #363 的 macOS 全高导航侧边栏、窗口控制融合、固定导航/收藏分组和导航条目双态视觉证据。
---

# Issue #363 — macOS 全高导航侧边栏证据

## 结论

macOS Workspace 已改为 Full-Height Navigation Sidebar：

- 侧边栏从窗口内顶边贯穿至底部，不再从全宽标题栏下方才开始。
- 红黄绿窗口控制键与侧边栏折叠按钮位于同一顶部水平基准线。
- 右侧项目 Tabs 从工作区左边界开始，窗口控制、折叠按钮和项目 Tabs 的中心线均为 `113px`。
- 侧边栏按 `固定导航 → 当前团队 → 收藏` 的层级纵向排列。
- 个人资料固定在侧边栏底部。
- 所有同层导航条目统一 `20px` 图标列、`10px` 左内边距、`18px` 单行标签和 `38px` 行高。
- 选中态使用 `999px` 全圆角半透明浅灰胶囊，图标、标签和计数均为系统强调色。
- 未选中态无背景，图标为中性灰，标签保持高对比正文色。
- 折叠后 traffic lights 与折叠按钮位置不变，折叠按钮切换为“展开侧边栏”。

## Before / After

| Before | After（亮色） | After（深色） |
| --- | --- | --- |
| [旧版：标题栏下方的侧边栏](before-macos-sidebar-1440x1000.png) | [全高侧边栏](after-macos-sidebar-light-1440x1000.png) | [深色模式](after-macos-sidebar-dark-1440x1000.png) |

- [折叠状态 1440×1000](after-macos-sidebar-collapsed-1440x1000.png)
- [紧凑窗口 1180×800](after-macos-sidebar-light-1180x800.png)

## 实测布局

1440×1000：

| 项目 | 结果 |
| --- | --- |
| Window frame | 1368×900px |
| Sidebar | 226×898px，从窗口内顶边贯穿到底边 |
| Top chrome | 42px |
| Traffic lights / 折叠按钮 | 中心线均为 113px，偏差 0 |
| Project Tabs | 中心线 113px，距工作区左边界 13px |
| 固定导航 / 当前团队 / 收藏 | 三组顺序正确 |
| 顶层导航条目 | 7 个 |
| 统一图标 X | 58px |
| 统一标签 X | 88px |
| 统一左内边距 | 10px |
| 统一圆角 | 999px |
| 条目高度 | 38px |
| 页面横向 / 纵向溢出 | 无 / 无 |

1180×800：

- Sidebar 为 210px，项目 Tabs 仍从工作区边界开始。
- Traffic lights、折叠按钮、项目 Tabs 中心线一致。
- 页面无横向或纵向溢出。

## 状态视觉

| 状态 | 实测 |
| --- | --- |
| 选中“需求工单” | 半透明灰胶囊 `rgb(28,28,30) / 8%`，图标与标签 `rgb(0,122,255)`，圆角 999px |
| 未选中“个人时间块” | 背景透明，图标 `rgb(110,110,115)`，标签 `rgb(28,28,30)` |
| 折叠 | Sidebar 宽度 0；traffic lights 与折叠按钮坐标不变；`aria-expanded=false` |
| 展开 | Sidebar 恢复 226px；折叠按钮回到“收起侧边栏”状态 |

## 交互结果

[完整结果 JSON](macos-sidebar-results.json)：30/30 检查通过。

- 展开/收起时侧边栏与右侧工作区同步布局，无标题栏基线下沉或按钮跳动。
- 点击业务对象后选中胶囊、图标和标签同步迁移。
- 恢复“需求工单”后 `aria-current=page` 正确。
- Console / page runtime exceptions：0。

## 验收 URL

```text
?platform=macos&theme=light&mode=workList
```

折叠状态：

```text
?platform=macos&theme=light&mode=workList&sidebar=collapsed
```

## 证据边界

本轮只修改静态交互 Demo、Demo 说明和证据。未修改生产 SwiftUI。正式实现应使用 macOS `NavigationSplitView`/`List(selection:)`、原生 traffic-light 区域、SwiftUI `.toolbar` 与系统 Material，并在真实 App 中验证键盘焦点、VoiceOver、全屏和窗口缩放。
