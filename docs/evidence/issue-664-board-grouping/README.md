---
slug: /evidence/issue-664-board-grouping
title: 看板分组与跨窗口验证
type: evidence
status: review
updated: "2026-12-30"
owner: "@Nea541"
keywords:
  - 看板
  - 优先级
  - 状态
  - iOS
  - macOS
description: 对照移动四格和桌面四栏的两种分组方式，记录切换、作用域、权限与交互验证。
---

# 看板分组与跨窗口验证

[任务 #664](https://github.com/Nea541/Kshift/issues/664) · [界面规范](../../specs/ui.md) · [操作说明](../../release-notes/2026-12-29-mobile-hig.md#切换看板分组)

点看板右上角「…」即可选择「按优先级」或「按状态」。移动端保持十字四格，桌面端保持横向四栏。分组偏好使用现有的工作区、项目、标签页存储范围。

## 移动端

| 原菜单 | 增加分组选择后 | iPhone 菜单 |
| --- | --- | --- |
| ![原菜单](mobile-before.png) | ![分组位于菜单顶部](mobile-menu.png) | ![iPhone 原生菜单](iphone-menu.png) |

| 看板按优先级 | 看板按状态 | 完成 Ship brief 后 |
| --- | --- | --- |
| ![移动端优先级](mobile-priority.png) | ![移动端状态](mobile-status.png) | ![任务进入已完成](mobile-done.png) |

- Mac 360 × 738pt。四格尺寸均为 159 × 280pt，水平和垂直间距均为 10pt。切换前 P0 至 P3 分别为 1、2、3、0 项，切换后按状态分别为 2、2、1、1 项。每格的标题可点击高度为 44pt，任务总数始终为 6。
- 在第一格勾选 Ship brief，四格计数变为 1、2、1、2。恢复后点「进行中」可查看[包含两条任务的分组列表](mobile-list.png)。从桌面改为按优先级，再缩到 [402 × 710pt](mobile-return.png)，继续显示优先级四格。
- iPhone 17e 模拟器检查[状态四格](iphone-status.png)、[进行中列表](iphone-list.png)、[深色](iphone-dark.png)和[辅助字号](iphone-large.png)。点进状态列表新建时检查编辑器预填的状态。取消后可以从列表直接切换回按优先级，原来的局部条件被清除。[只读项目](iphone-viewer.png)可切换分组，未显示新建、完成或删除入口。

## 桌面端

| 调整前 | 切换到按优先级 |
| --- | --- |
| ![原状态栏](desktop-before.png) | ![优先级四栏](desktop-priority.png) |

- 1480pt 实窗的[分组菜单](desktop-menu.png)保留刷新操作。在[状态列](desktop-status.png)中，卡片保留优先级。优先级列的卡片显示未完成任务所处的状态。另检查了 [1142pt](desktop-1142.png) 与 [940pt](desktop-940.png) 下的列宽和可见范围。
- 在隔离的 Launch Room 演示项目里，右键「移动到」将 Ship brief 从 P1 改到 P2，状态仍为待处理，任务版本升至 2。切换为状态列后版本仍为 2。再移入受阻列，版本升至 3，优先级仍为 P2，备注与负责人保留。[移动后的界面](desktop-move.png)显示该任务位于第三栏。
- [窗口及辅助功能数据](measurements.json)包含 13 个检查点和 5 次辅助功能审计。审计均为零问题。右键菜单与拖放共用移动命令。模拟拖放未观察到跨列投放，未把实际拖拽手势记为通过。

## 验证边界

- 应用提交 44e5ccb6。macOS、iOS 模拟器 Debug 构建通过。Swift 测试中 459 项 XCTest 和 9 项 Swift Testing 通过，14 项按环境跳过。包含旧偏好兼容、跨标签隔离、搜索和筛选保持、读写权限、状态与优先级移动及任务关联数据保留。
- iPhone 模拟器浅色 3 项、深色 2 项通过。首次自动点击「按优先级」后菜单仍打开。加入等待编辑器与键盘关闭的断言后重跑通过。其中一次系统动画通知延迟，同一场景在另一台隔离模拟器上也通过。未做实体 iPhone 验收。
- R0、Spec、能力目录、平台边界、反向覆盖、CLI 合同及关联审计通过。构建路径检查仍报告主线已有的 4 条命令未指定构建路径。此次本地构建使用 build/DerivedData。
