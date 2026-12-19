---
slug: /evidence/issue-506-home-workspace-demo
title: Issue #506 — 首页三栏文件工作台 HTML Demo
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - HTML Demo
  - 待办
  - 日历
  - 笔记
  - 文件树
  - Markdown
description: 记录首页三栏文件工作台 HTML Demo 的骨架、Slot Manifest、响应式断点、粗粒度状态、Chrome 交互验证与最终截图。
---

# Issue #506 — 首页三栏文件工作台 HTML Demo

## 结论

PASS（静态 HTML / Slot 契约检查与 headless Chrome 交互验证全部通过，等待 PR 合并）。本轮只交付信息架构、布局分区、组件插槽与最小评审链路，不修改生产 SwiftUI，也不锁死最终视觉样式。

## 交付物

- Demo：[`docs/design/kshift-home-workspace-demo.html`](../../design/kshift-home-workspace-demo.html)
- 主 Demo 场景快捷入口：[`docs/design/kshift-interaction-demo.html`](../../design/kshift-interaction-demo.html) 新增「首页 · 三栏笔记工作台」入口
- Slot Manifest / 状态矩阵 / 响应式声明：[`docs/design/interaction-demo.md`](../../design/interaction-demo.md) 第 9 节

本地入口：`http://127.0.0.1:8766/docs/design/kshift-home-workspace-demo.html`。GitHub Pages 入口：`https://nea541.github.io/Kshift/kshift-home-workspace-demo.html`。

## 信息架构

- 左栏：Workspace Switcher；`收件箱 / 今日 / 最近 7 天 / 最近 30 天` 智能分组；个人本地 Kshift 文件夹与文件目录树；底部 Todo 状态栏（待办 / 完成 / 逾期计数、完成进度、状态过滤）。
- 中栏：按 `已逾期 / 今天 / 明天 / 之后 / 无日期 / 已完成` 分组的 Todo 文件列表；支持完成切换、搜索、范围过滤、选择联动与快速捕获。
- 右栏：文件类型 / 标题 / `Kshift/相对路径.md`、元数据 chips、Markdown 渲染预览与源码编辑切换；支持标题、强调、del、行内代码、代码块、引用、无序 / 有序列表、TODO / 有序 TODO 与链接。
- 响应式：desktop 三栏；medium 两栏 + 列表 / 预览切换；compact 单栏 + 左侧导航抽屉。

## 截图

| 场景 | 截图 |
| --- | --- |
| Desktop · Light | ![Desktop light](after/desktop-light.png) |
| Desktop · Dark | ![Desktop dark](after/desktop-dark.png) |
| Desktop · Markdown Note Preview | ![Desktop note preview](after/desktop-preview-note.png) |
| Desktop · Slot Outline | ![Desktop slots](after/desktop-slots.png) |
| Desktop · Empty / recovery | ![Desktop empty](after/desktop-empty.png) |
| Medium · List | ![Medium list](after/medium-list.png) |
| Medium · Preview | ![Medium preview](after/medium-preview.png) |
| Compact · List | ![Compact list](after/compact-list.png) |
| Compact · Navigation Drawer | ![Compact drawer](after/compact-drawer.png) |

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| HTMLParser（新 Demo 与主 Demo） | PASS — 两个文件均可解析 |
| Slot / data-component / id 静态检查 | PASS — 10 个必需 slot、11 个必需 component 全部存在；0 个重复 id；0 个外部资源加载；主 Demo 链接存在；Slot Manifest 全部登记 |
| Chrome DevTools Protocol 交互检查（headless Chrome / CDP） | PASS — 30/30 checks passed，0 个运行时 exception；见 [browser-results.json](browser-results.json) 与 [static-result.json](static-result.json) |
| 交互覆盖 | PASS — 智能分组切换、文件树选择、Markdown 渲染（标题 / task list / quote / code / link）、Todo 完成切换、状态栏计数、快速捕获新建文件、Markdown 编辑 / 预览切换、medium 列表 / 预览切换、compact 抽屉、空态恢复 |
| 响应式覆盖 | PASS — 1440×900 desktop、920×800 medium、390×844 compact；compact 无文档级横向溢出；Dark / Light 与 Slot Outline 已截图 |
| `python3 scripts/check_docs.py` | PASS — 262 Markdown files、18 JSON files、259 unique slugs |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |

## 证据边界与未运行项

- 本 Task 是 HTML Demo / 信息架构夹具，不修改生产 SwiftUI / AppKit / UIKit，不连接生产服务、PostgreSQL、FFI 或真实本地文件系统。
- 生产首页实现由 #502 在 #501 文档合同合并后承担；本地 `.md` 文件镜像由 #503 承担。
- Demo 中的「编辑」与「快速捕获」只修改当前页面内存 fixture，用于验证交互路径；不伪造服务端持久化成功。
- iOS 真机、VoiceOver 实机、SwiftUI AX audit 与生产性能指标未运行，因为这些属于后续实现与 Acceptance #504 的证据范围。
- Demo 的临时 CSS 仅用于让骨架可读，不是最终 Design Token / 视觉验收基准。
