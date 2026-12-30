---
slug: /evidence/v0.9.0-release
title: Kshift v0.9.0 发布验证
type: report
status: review
updated: "2026-12-30"
owner: "@Nea541"
keywords:
  - v0.9.0
  - Stable
  - macOS
  - PostgreSQL
description: 记录 macOS 和服务端的升级、回滚与运行验证，区分本机制品和 GitHub 候选。
---

# Kshift v0.9.0 发布验证

[发布任务 #659](https://github.com/Nea541/Kshift/issues/659) · [发布说明](../../../release/notes/v0.9.0.md) · [界面对照](../issue-656-mobile-hig/README.md)

本轮产品变更由 [#657](https://github.com/Nea541/Kshift/pull/657) 和 [#658](https://github.com/Nea541/Kshift/pull/658) 交付。下列测试针对本地构建。GitHub 需从同一 main 提交重建 macOS、服务端和源码，并验证各平台源码输入摘要。iOS 为内部测试，Windows 仅 Preview。

## 运行验证

| 范围 | 环境与结果 | 原始记录 |
| --- | --- | --- |
| Server | macOS arm64，PostgreSQL 18.6 临时实例。健康、迁移、备份恢复、启动恢复和日志共 5 项通过。由 v0.8.0 迁移后样例项目保留。 | [运行记录](../../../release/evidence/server-runtime.json) · [本机制品复核](server-exact.json) |
| macOS | 版本 0.9.0，ad-hoc 签名。安装、升级、卸载、回滚、Liquid Glass、辅助功能和性能共 7 项通过。DMG 与 ZIP 可执行文件一致。 | [运行记录](../../../release/evidence/macos-runtime.json) · [本机制品复核](mac-exact.json) |
| 辅助功能 | 258 个元素，未报告问题。 | [外部检查](macos-accessibility-audit.json) · [截图](macos-accessibility.png) |
| 启动 | 三次从启动到可截图，平均 1380 毫秒，最大 1389 毫秒。 | [首次](macos-performance-1.png) · [第二次](macos-performance-2.png) · [第三次](macos-performance-3.png) |

服务端使用干净提交 738d054b，macOS 使用 f8274843。两次提交之间没有变更服务端构建输入。两份证据在 f8274843 上均以 exact 模式复核。基线 ZIP 与服务端压缩包均已核对 v0.8.0 发布清单。测试数据库独立于用户项目，工作流结束后实例已关闭。

## 打包复测

[上一候选构建](https://github.com/Nea541/Kshift/actions/runs/52703531404)的 macOS 打包任务连续三次失败，未进入 Draft。日志确认三次构建和签名均已完成，后续工具没有输出详细错误，未能确认具体原因。

f8274843 使用不启用 Spotlight 索引的临时 HFS+ 镜像，保留打包工具的诊断输出。创建失败会清除本次的临时文件，最多尝试三次。只有完成镜像校验才会生成最终 DMG。新增测试模拟一次失败后恢复，以及连续失败时保留退出码、清理临时文件且不发布不完整镜像。

重新打包后，本地应用可执行文件与原候选本地版本逐字节一致。重新生成了 macOS 运行证据，签名校验和全部运行检查仍生效。

## 桌面与移动窗口

桌面验收第一次沿用了 macOS 记住的窄窗尺寸，找不到桌面侧栏。复测仅为各测试进程传入宽 1180pt 的窗口启动参数，保留原检查脚本与全部断言。检查覆盖[浅色](macos-liquid-glass-light.png)、[深色](macos-liquid-glass-dark.png)与[升级](macos-upgrade.png)。[大字号截图](macos-large-text.png)和浅色图的摘要相同，无法仅凭这张图判断字号缩放。另见 [iPhone 模拟器辅助字号](../issue-656-mobile-hig/quadrants/large.png)。实体 iPhone 未验收。

同一 macOS Release 应用另在 360 × 738pt 窗口中检查[四象限](mobile-board.png)、[勾选后的位置](mobile-checked.png)与展开列表、返回、打开和关闭菜单。[七个检查点](mobile-board.json)记录窗口数量和控件位置。项目使用隔离演示数据。
