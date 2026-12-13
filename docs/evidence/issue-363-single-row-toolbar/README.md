---
slug: /evidence/issue-363-single-row-toolbar
title: Issue #363 — macOS 单行个人计划工具栏证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - macOS
  - Toolbar
  - Personal Planner
  - Interaction Demo
  - Layout
description: 记录 Issue #363 将 macOS 个人计划双行工具栏合并为单行、移除重复视图 Tab，并保持矩阵筛选和时间导航可用的验收证据。
---

# Issue #363 — macOS 单行个人计划工具栏证据

## 结论

macOS 个人计划已从两行 toolbar 合并为一整行：

- 左侧：矩阵筛选、日 / 周 / 月粒度。
- 右侧：上一范围、今天、下一范围、刷新、设置、新建。
- 所有控件共享同一水平中心线。
- 删除第二行 `.personal-toolbar`。
- 删除个人计划中重复且只有一个选项的“排期”视图 Tab。
- 矩阵弹层从旧第二行工具栏中解耦，macOS 和 iPhone 菜单仍可打开同一个筛选面板。
- 新建按钮保持在 toolbar trailing edge。

## Before / After

| Before（两行 toolbar） | After（亮色） | After（深色） |
| --- | --- | --- |
| [旧版两行](before-two-row-toolbar-1440x1000.png) | [新版单行](after-single-toolbar-light-1440x1000.png) | [新版深色](after-single-toolbar-dark-1440x1000.png) |

- [矩阵筛选打开态](after-single-toolbar-matrix-1440x1000.png)
- [1180×800 单行布局](after-single-toolbar-light-1180x800.png)

## 实测布局

1440×1000：

| 项目 | 结果 |
| --- | --- |
| Main toolbar | 1139×48px |
| Toolbar line | 1111×34px |
| 左组 | 234.4×34px |
| 日期导航 | 111.5×28px |
| 右侧动作 | 179.2×30px |
| 所有控件中心线 | 158px，唯一值 1 |
| 旧 `.personal-toolbar` | 0 个 |
| 重复“排期” View Tab | 已隐藏 |
| 新建按钮 | toolbar trailing edge |
| 页面横向 / 纵向溢出 | 无 / 无 |

1180×800：

- Toolbar 947×48px，line 919×34px。
- 左侧组 234.4px、日期导航 111.5px、右侧动作 179.2px。
- 三组中心线均为 158px。
- `toolbar-line.scrollWidth === clientWidth`，无横向溢出。

## 交互结果

[完整结果 JSON](single-row-toolbar-results.json)：24/24 检查通过。

- 点击“周”后，范围从单日切换为本周。
- 点击下一范围后，周范围前进到 12 月 14–20 日。
- 矩阵筛选打开 15 个类型 × 紧急度单元格，弹层完整位于窗口内。
- 新建按钮仍位于 toolbar 最右侧。
- iPhone 主工具栏保持隐藏；从右上菜单打开矩阵筛选仍正常，弹层 340×477px。
- Console / page runtime exceptions：0。

## 验收 URL

```text
?platform=macos&theme=light&scenario=personalDay
```

矩阵打开态：

```text
?platform=macos&theme=light&scenario=personalDay&matrix=open
```

## 证据边界

本轮只修改静态交互 Demo、Demo 说明和证据。未修改生产 SwiftUI。正式实现应使用单一 SwiftUI toolbar，矩阵筛选与粒度使用 leading toolbar items，时间导航、刷新和新建使用 trailing toolbar items，并保持 macOS 28–34pt 紧凑密度。
