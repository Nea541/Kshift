---
slug: /evidence/v0.9.0-release
title: Kshift v0.9.0 发布验证
type: report
status: review
updated: "2026-12-31"
owner: "@Nea541"
keywords:
  - v0.9.0
  - Stable
  - macOS
  - PostgreSQL
description: 记录 macOS 和服务端的升级、回滚与运行验证，区分本机制品和 GitHub 候选。
---

# Kshift v0.9.0 发布验证

[发布任务 #659](https://github.com/Nea541/Kshift/issues/659) · [发布说明](../../../release/notes/v0.9.0.md) · [看板分组验证](../issue-664-board-grouping/README.md) · [界面对照](../issue-656-mobile-hig/README.md)

本轮产品变更由 [#657](https://github.com/Nea541/Kshift/pull/657)、[#658](https://github.com/Nea541/Kshift/pull/658)、[#662](https://github.com/Nea541/Kshift/pull/662) 和 [#664](https://github.com/Nea541/Kshift/pull/664) 交付。下列测试针对本地构建。GitHub 需从同一 main 提交重建 macOS、服务端和源码，并验证各平台源码输入摘要。iOS 为内部测试，Windows 仅 Preview。

## 运行验证

| 范围 | 环境与结果 | 原始记录 |
| --- | --- | --- |
| Server | macOS arm64，PostgreSQL 18.6 临时实例。健康、迁移、备份恢复、启动恢复和日志共 5 项通过。由 v0.8.0 迁移后样例项目保留。 | [运行记录](../../../release/evidence/server-runtime.json) · [本机制品复核](server-exact.json) |
| macOS | 版本 0.9.0，ad-hoc 签名。安装、升级、卸载、回滚、Liquid Glass、辅助功能和性能共 7 项通过。DMG 与 ZIP 可执行文件一致。 | [运行记录](../../../release/evidence/macos-runtime.json) · [本机制品复核](mac-exact.json) |
| 辅助功能 | 258 个元素，未报告问题。 | [外部检查](macos-accessibility-audit.json) · [截图](macos-accessibility.png) |
| 启动 | 三次从启动到可截图，平均 1445 毫秒，最大 1455 毫秒。 | [首次](macos-performance-1.png) · [第二次](macos-performance-2.png) · [第三次](macos-performance-3.png) |

macOS 和服务端均从干净的 [f766983b](https://github.com/Nea541/Kshift/commit/f766983b9169f76730727466fe7355c6334b7d5a) 构建。两份运行记录在合并提交 f766983b 上以 exact 模式复核，覆盖项目源文件摘要和本机制品。基线 ZIP 与服务端压缩包均已核对 v0.8.0 发布清单。测试数据库独立于用户项目，工作流结束后实例已关闭。

## 构建历史

[早期候选构建](https://github.com/Nea541/Kshift/actions/runs/52703531404)的 macOS 打包任务连续三次失败，未进入 Draft。日志确认三次构建和签名均已完成，后续工具没有输出详细错误，未能确认具体原因。

f8274843 使用不启用 Spotlight 索引的临时 HFS+ 镜像，保留打包工具的诊断输出。创建失败会清除本次的临时文件，最多尝试三次。只有完成镜像校验才会生成最终 DMG。新增测试模拟一次失败后恢复，以及连续失败时保留退出码、清理临时文件且不发布不完整镜像。

[旧候选 30d076a6](https://github.com/Nea541/Kshift/actions/runs/52707470887) 已通过打包检查，但未包含 #662 的优先级代号。为在 v0.9.0 中交付这次调整，[旧审批](https://github.com/Nea541/Kshift/actions/runs/52708660334) 已在创建草稿前取消。上述运行证据来自加入 #662 后重新构建的应用和服务端。

[旧候选 35618a8c](https://github.com/Nea541/Kshift/actions/runs/52715710680) 的 macOS、服务端和源码均已通过，但未包含 #664 的看板分组。为在 v0.9.0 中交付分组切换，[旧审批 52716931767](https://github.com/Nea541/Kshift/actions/runs/52716931767) 已在创建草稿前取消。本次运行证据来自加入 #664 后重新构建的应用和服务端。

## 桌面与移动窗口

桌面验收第一次沿用了 macOS 记住的窄窗尺寸，找不到桌面侧栏。复测仅为各测试进程传入宽 1180pt 的窗口启动参数，保留原检查脚本与全部断言。检查覆盖[浅色](macos-liquid-glass-light.png)、[深色](macos-liquid-glass-dark.png)与[升级](macos-upgrade.png)。桌面[大字号截图](macos-large-text.png)用于复核启动页。移动端辅助字号另见 [iPhone 模拟器截图](../issue-656-mobile-hig/priority/large.png)。实体 iPhone 未验收。

### 移动看板

在两个窗口运行隔离演示项目。实测程序与 macOS ZIP 内可执行文件一致。两个窗口首次打开时均为默认的按优先级分组，标题为「优先级」，四格均显示 P0、P1、P2、P3 代号与原说明。完成任务后，它在所属格末尾显示，恢复后回到原顺序。点 P1 打开单格列表时保留代号，返回按钮朗读「返回优先级」。

| 窗口 | 看板 | 操作后 | 实测记录 |
| --- | --- | --- | --- |
| 360 × 738pt | ![优先级看板](mobile-board.png) | ![勾选 P1 任务](mobile-checked.png) | [七个状态](mobile-board.json) |
| 402 × 710pt | ![优先级看板](mobile-board-402.png) | ![P1 任务列表](mobile-list.png) | [七个状态](mobile-board-402.json) |

两组检查都覆盖打开看板、勾选、恢复、展开、返回、打开菜单和关闭菜单。每组五次辅助功能检查的报告均为零问题。[原界面与最新对照](../issue-656-mobile-hig/README.md#优先级标题)同时记录了 iPhone 模拟器的验证结果。按状态分组、桌面端四栏与右键「移动到」的验证见[看板分组验证](../issue-664-board-grouping/README.md)，桌面跨列拖放手势仍需人工复验。
