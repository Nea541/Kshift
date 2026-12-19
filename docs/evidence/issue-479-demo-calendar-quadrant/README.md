---
slug: /evidence/issue-479-demo-calendar-quadrant
title: Issue #479 — HTML Demo 边界契约与 Slot 骨架
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - Information Architecture
  - Slot Manifest
  - Component Map
  - State Matrix
  - Handoff Contract
  - Responsive Grid
description: 记录 Kshift HTML Demo 的边界模型、Slot Manifest、Component Map、State Matrix、流程门禁、防劣化治理、Before/After 与实际校验证据。
---

# Issue #479 — HTML Demo 边界契约与 Slot 骨架

- Issue：[#479](https://github.com/Nea541/Kshift/issues/479)
- PR：[#480](https://github.com/Nea541/Kshift/pull/480)
- 交付分支：`issue/479-demo-calendar-quadrant`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-479-demo-calendar-quadrant`
- 交付文档：[docs/design/interaction-demo.md](../../design/interaction-demo.md)
- 实现文件：[docs/design/kshift-interaction-demo.html](../../design/kshift-interaction-demo.html)
- 本地验收 URL：`http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html`

## Before / After

所有 Before 图片是上一版高保真视觉 Demo，After 图片是本次“信息架构与交互骨架载体”边界版本。HTML Demo 不作为最终视觉验收基准；视觉稿与 Design Token 由 UI 设计单独提供。

| 场景 | Before（高保真原型） | After（结构骨架与 Slot 契约） |
| --- | --- | --- |
| 桌面个人日视图 | ![Before desktop week](before/rich-demo-desktop-week.png) | ![After desktop personal day](after/skeleton-desktop-personal-day.png) |
| 桌面需求四象限 + 编辑 Drawer | - | ![After desktop quadrant editor](after/skeleton-desktop-issues-quadrant-editor.png) |
| 移动个人周视图 | ![Before mobile week](before/rich-demo-mobile-week.png) | ![After mobile personal week](after/skeleton-mobile-personal-week.png) |
| 移动需求四象限 + 详情 Drawer | ![Before mobile quadrant](before/rich-demo-mobile-quadrant.png) | ![After mobile quadrant detail](after/skeleton-mobile-issues-quadrant-detail.png) |

## 边界模型与角色分工

| 范围 | 负责方 | 本次交付 |
| --- | --- | --- |
| Demo 产出方（PM / 交互 / FE 占位） | Demo | 页面壳层、响应式栅格与断点声明、状态粗粒度占位、语义命名、Slot 挂载点契约、最小评审链路 |
| UI 设计 | UI | 视觉稿与 Design Token；不以 HTML Demo 作为视觉验收基准 |
| QA 测试 | QA | 基于状态矩阵编写用例；不基于 Demo 临时样式提 UI Bug |
| 正式 Coding（FE 研发） | FE | Design Token、组件库、ARIA / 键盘导航、完整六态、真实数据绑定、性能与埋点 |

Demo 明确排除：圆角、阴影、色板、品牌视觉、字号与行高微调、图标库最终选型、动效曲线、组件内部私有样式、生产级业务逻辑与接口联调。

![Boundary roles and exclusions](after/skeleton-boundary-rules.png)

### 响应式断点声明

- `viewport=desktop`（结构画布 ≥ 1200px）：Header 52px；Sidebar 220px + Main 自适应 + Drawer 320px（打开时）。
- `760px–1199px`：Sidebar 可折叠，Main 占满剩余宽度；Drawer 浮层化由正式 Coding 落地。
- `< 760px` 或 `viewport=mobile`：单列结构流 Header → Sidebar 入口 → Main → Drawer → Bottom Nav；FAB 不遮挡 Bottom Nav。

## 交接契约

### Slot Manifest

页面底部 `Slot Manifest` 自动读取全部结构模板并生成：

- `data-slot`
- `data-component`
- `layout-region`
- `kind`
- `collapsible`
- `hideable`
- `min-size`
- `max-size`
- `repeat`
- 结构职责契约

### Component Map

`Component Map` 将 `data-component` 映射到覆盖 Slot、目标组件库占位和核心职责。目标组件库列固定为 `TBD — 正式 Coding 接入组件库后锁定`，不提前锁定组件库或视觉实现；职责文本不包含 CSS。

### State Matrix

每个唯一 Slot 都声明六态：`Initial / Loading / Empty / Error / NoPermission / PartialData`，并附 `data-slot-empty-note` 与 `data-slot-error-note`。Demo 只显示 `main.state-outlet` 的粗粒度占位文本，不实现业务状态。

![Handoff manifest and component map](after/skeleton-handoff-manifest.png)

![State matrix](after/skeleton-state-matrix.png)

![State placeholder loading](after/skeleton-state-loading.png)

## 流程门禁与防劣化治理

| Gate | 当前状态 | 检查内容 |
| --- | --- | --- |
| Demo 评审准入 | `PASS` | 15 个视图模板 + 2 个 Drawer 模板齐全；关键路径与 URL 恢复可用；Slot 命名通过校验 |
| Demo 交接准出 | `PASS（自动项） / PENDING` | 无内联样式依赖；六态与 Empty / Error 注释完整；待 PM / UI / FE 人工确认边界 |
| Coding 验收准入 | `NOT RUN` | 替换 Wireframe 辅助线、接入 Design Token、覆盖全量边界态与埋点由正式 Coding 执行 |

治理规则：

- Demo 仅在评审期有效；上线后即归档，不维护双份代码。
- 独立目录或原型分支存放；禁止直接 `copy-paste` 到业务工程。
- 交互变更先更新契约说明；视觉变更只走 UI 设计稿 + Design Token 通道。

![Gates](after/skeleton-gates.png)

![Governance](after/skeleton-governance.png)

## 实现摘要

- `docs/design/kshift-interaction-demo.html`：1207 行静态 HTML（生成后），无外部依赖。
- 固定壳层：Header / Sidebar / Main / Drawer / Mobile Bottom Nav / FAB。
- 结构模板：15 个 Scenario / View 模板 + 2 个 Drawer 模板，共 17 个 `<template>`。
- 静态 Slot 节点：105 个。
- 唯一 `data-slot`：80 个。
- 唯一 `data-component`：77 个。
- HTML 内唯一 `id`：136 个，无重复。
- 默认活动 DOM Slot：33 个（`personal/day`、`drawer=closed`、`state=normal`）。
- 每个 Slot 具备：`data-slot`、`data-component`、`id`、`data-layout-region`、`data-slot-kind`、`data-slot-owner`、`data-slot-contract`、`data-slot-collapsible`、`data-slot-hideable`、`data-slot-min-size`、`data-slot-max-size`、`data-slot-states`、`data-slot-empty-note`、`data-slot-error-note`、匹配的 HTML 注释契约。
- 所有 105 个 Slot 均声明 `Initial,Loading,Empty,Error,NoPermission,PartialData`。
- Demo 控件支持 `viewport / scenario / view / drawer / state` 五参数与 URL 参数恢复；四条评审快捷路径可一键切换。
- 页面底部自动生成 Slot Manifest、Component Map、State Matrix，并暴露 `window.__kshiftSlotAudit`。

## 静态结构审计

| 检查 | 实际结果 |
| --- | --- |
| HTMLParser 解析 | PASS |
| Slot 必需属性完整 | PASS — 105/105，缺失 0 |
| 唯一 `id` | PASS — 136 个，重复 0 |
| Slot 前置注释匹配 | PASS — 105/105 |
| 六态声明覆盖 | PASS — 105/105 |
| `data-component` 映射 | PASS — 80/80 Slot 名称覆盖，77/77 组件非空 |
| Slot 跨模板契约冲突 | PASS — 0 |
| 禁止视觉属性词汇 | PASS — `border-radius` / `box-shadow` / `text-shadow` / `gradient` / `backdrop-filter` / `transition` / `animation` 均未出现 |
| 内联 `style` 属性 | PASS — 0 |
| 外部依赖 | PASS — 无 `<svg>` / `<img>` / `<link>` / `<script src>` / `http(s)://` |
| 内联脚本 `node --check` | PASS |

## 浏览器 Smoke

| 检查 | 实际结果 |
| --- | --- |
| 15 个 Scenario / View 模板 | PASS — 15/15，活动根 Slot 与模板一一对应 |
| `window.__kshiftSlotAudit.ok` | PASS — 每次视图 / 状态 / Viewport 切换后均为 `true` |
| 状态占位 `initial / loading / empty / error / no-permission / partial-data` | PASS — 6/6，非 `normal` 时视图模板不挂载，仅显示 `main.state-outlet` 粗粒度占位 |
| Drawer `closed / detail / editor` | PASS — 3/3，detail 挂载 `drawer.detail.sections`，editor 挂载 `drawer.editor.form` |
| 最小评审链路预设 | PASS — 4/4，点击后五个控件与 URL 同步更新 |
| URL 参数恢复 | PASS — `viewport / scenario / view / drawer / state` 五参数恢复成功 |
| 390px 窄屏 | PASS — `documentElement.scrollWidth = 390 = innerWidth`；`frame.scrollWidth = 356 = clientWidth`，无横向溢出 |
| 页面运行错误 | PASS — 0 个 `pageerror`；Playwright 路由拦截静态服务器自动 `/favicon.ico` 404 后无控制台错误 |
| 门禁状态 | PASS — Entry gate `pass`；Exit gate `automated-pass-pending-signoff`；Coding gate `not-run` |

## 执行检查

| 检查 | 实际结果 |
| --- | --- |
| `node --check`（抽取内联脚本） | PASS |
| `git diff --check` | PASS |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| Issue 关系审计（#479） | PASS — 0 errors / 0 warnings |
| Worktree 审计 | PASS — 当前 worktree clean、无未推送 commit、分支可审计 |
| 平台边界检查 | PASS |
| Capability catalog 检查 | PASS — catalog 未变化，PR 使用 N/A + 既有 snapshot |
| Reverse coverage 检查 | PASS |

## 证据边界

- 本证据只证明信息架构、布局分区、Slot 契约、粗粒度状态占位和最小评审链路。
- 不证明最终视觉、圆角、阴影、色板、字号、图标库、动效或组件内部样式。
- 不证明 ARIA / 键盘导航、业务状态机、真实数据绑定、异常兜底、性能指标或埋点。
- 不以 HTML Demo 替代 Local App、真机、VoiceOver 或生产服务验收。
