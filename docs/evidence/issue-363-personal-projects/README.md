---
slug: /evidence/issue-363-personal-projects
title: Issue #363 — 侧栏项目切换证据
type: evidence
status: review
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - Project Picker
  - Team Roster
  - Personal Planner
  - Interaction Demo
  - Acceptance
description: 记录 Research #363 的侧栏项目下拉、团队成员联动和个人上下文保持静态交互证据。
---

# Issue #363 — 侧栏项目切换证据

## 结论

侧栏已移除“个人空间 / 团队空间”分段控件，以及“始终置顶 / 选择数据域 / 点击联动画布”等解释性文字。顶部改为当前项目下拉列表：

- `Launch Room`
- `Customer Follow-up`
- `GitHub 项目中枢`

项目切换会同步项目 Tabs、团队成员 roster、人员排期、需求工单和负责人选项。个人时间块及当前个人选择保持不变。

## Before / After

- [Before：空间分段控件](before-space-switcher-1440x1000.png)
- [After：Launch Room 亮色](after-project-picker-1440x1000.png)
- [After：Customer Follow-up 深色](after-project-picker-dark-1440x1000.png)
- [After：GitHub 项目中枢 1180×800](after-project-picker-1180x800.png)
- [After：Customer Follow-up Windows 1280×800](after-project-picker-windows-1280x800.png)

## 交互验证

- [project-switcher-results.json](project-switcher-results.json)：25/25 检查通过。
- `Launch Room`：Mia Chen / Noah Li / Ava Yang。
- `Customer Follow-up`：Ava Yang / Noah Li / Lena Zhou。
- `GitHub 项目中枢`：Mia Chen / Noah Li / Ravi Shah / Ava Yang。
- 在个人时间块视图中切换项目后，个人视图、当前对象与选中时间块 `PB-009` 保持不变。
- 在团队项目间切换时，人员排期同步为新项目 roster，当前业务对象保持不变。
- 侧栏项目下拉与窗口项目 Tabs 双向同步。

## 布局指标

| Viewport | Project picker | Document overflow | Sidebar overflow |
| --- | --- | --- | --- |
| 1440×1000 | 205×34 | 否 | 否 |
| 1180×800 | 189×34 | 否 | 否 |

## 实际检查

```text
HTML parser: PASS
node --check: PASS
Browser interaction smoke: PASS — 25/25
Runtime exceptions: 0
Horizontal overflow: 0
```

Demo 入口：

```text
http://127.0.0.1:8879/docs/design/kshift-interaction-demo.html?scenario=personalDay&platform=macos&theme=light&project=Launch%20Room
```

## 边界

本轮只修改静态交互 Demo、Demo 说明和验收证据；未修改生产 SwiftUI、Rust、协议、数据库或权限实现。生产 UI 仍需使用原生 macOS `Picker` / Menu 组件并进行 Local App 与真机验收。
