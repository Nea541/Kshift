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
  - Layout Check Fixture
  - Handoff Contract
  - Responsive Grid
description: 记录 Kshift HTML Demo 的边界模型、角色职责、Slot Manifest、Component Map、State Matrix、流程门禁、版本隔离、防劣化治理、内容层验证夹具、Before/After 与实际校验证据。
---

# Issue #479 — HTML Demo 边界契约与 Slot 骨架

- Issue：[#479](https://github.com/Nea541/Kshift/issues/479)
- PR：[#480](https://github.com/Nea541/Kshift/pull/480)
- 交付分支：`issue/479-demo-calendar-quadrant`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-479-demo-calendar-quadrant`
- 交付文档：[docs/design/interaction-demo.md](../../design/interaction-demo.md)
- 实现文件：[docs/design/kshift-interaction-demo.html](../../design/kshift-interaction-demo.html)
- 内容层夹具：[sandbox/layout-check](../../../sandbox/layout-check/README.md)
- 本地验收 URL：`http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html`；夹具：`http://127.0.0.1:8766/sandbox/layout-check/`
- GitHub Pages：<https://nea541.github.io/Kshift/>；夹具：<https://nea541.github.io/Kshift/sandbox/layout-check/>

## Before / After

Before 图片是上一版高保真视觉原型。After 是“信息架构与交互骨架载体”的当前版本：采用中性线框表达，提升结构可读性，但仍不是最终视觉稿。最终视觉与 Design Token 由 UI 设计另行交付。

| 场景 | Before（高保真原型） | After（结构骨架与 Slot 契约） |
| --- | --- | --- |
| 桌面个人周视图 | ![Before desktop week](before/rich-demo-desktop-week.png) | ![After desktop personal week](after/skeleton-desktop-personal-week.png) |
| 桌面需求看板 | - | ![After desktop issues board](after/skeleton-desktop-issues-board.png) |
| 桌面需求四象限 + 编辑 Drawer | - | ![After desktop quadrant editor](after/skeleton-desktop-issues-quadrant-editor.png) |
| 桌面流水线（左详情 / 右链路） | - | ![After desktop pipeline](after/skeleton-desktop-pipeline.png) |
| 移动个人周视图 | ![Before mobile week](before/rich-demo-mobile-week.png) | ![After mobile personal week](after/skeleton-mobile-personal-week.png) |
| 移动需求四象限 + 详情 Drawer | ![Before mobile quadrant](before/rich-demo-mobile-quadrant.png) | ![After mobile quadrant detail](after/skeleton-mobile-issues-quadrant-detail.png) |

### 评审可读性迭代

- 画布只保留可读的中文语义标签和线框结构；技术 `data-slot` / `id` 移到 `Slot Inspector`，避免每个 Slot 都显示一串调试文本。
- `Slot Inspector` 支持点击任一结构 Slot 查看组件、布局区域、尺寸约束、六态声明、Empty / Error 注释与稳定 ID。
- 边界理念、角色职责、Slot Manifest、Component Map、夹具对照、State Matrix、Gate 与治理默认收起，页面首屏聚焦应用骨架与当前交互状态。
- 个人时间轴、月历、人员矩阵、看板列、四象限、表格、来源阅读、工作流 / 流水线、Drawer 均改为结构线框，而不是纯文本占位。
- 流程与流水线调整为用户要求的“左侧当前聚焦节点详情，右侧完整流程链路”。
- 移动端 FAB 预留独立安全区域，不覆盖抽屉动作或 Bottom Nav。

| 边界摘要 | 边界理念、角色职责与排除项 |
| --- | --- |
| ![Boundary summary](after/skeleton-boundary-rules.png) | ![Role details](after/skeleton-role-details.png) |

| Slot Inspector | State Loading 占位 |
| --- | --- |
| ![Slot inspector](after/skeleton-slot-inspector.png) | ![State loading](after/skeleton-state-loading.png) |

## 边界模型与角色分工

### 核心定位

- **载体职责**：信息架构载体 + 交互骨架载体。
- **布局分区理念**：空间拓扑独立；壳层定义空间规则。
- **组件插槽契约**：控制反转；关注点分离（视觉样式独立 / 业务状态独立）；契约式设计（槽位名与约束稳定）；组合优于继承；协同与治理。
- **对齐对象**：PM / UE / FE / QA。
- **明确排除**：视觉设计定稿、业务状态实现、样式实现。

### 目标价值

- 评审期：前置暴露交互断点与信息层级问题。
- 协同期：降低需求评审与研发落地理解偏差。
- 质量保障：防止过时 Demo 样式污染正式代码。
- 工程效率：支持前端并行开发与组件库解耦。

### 角色职责边界

| 范围 | 负责方 | 本次交付 / 边界 |
| --- | --- | --- |
| Demo 产出方 | PM（交互设计）/ FE 占位开发 | 壳层结构、响应式栅格与断点、粗粒度状态占位、语义命名、`data-slot` / `data-component` / `id` / 注释契约、最小评审链路 |
| 基础视觉验收层 | 独立验证夹具 | `sandbox/layout-check`；验证壳层断点、长文案截断、折叠态对齐、基础主题切换；不绑定业务 Coding |
| UI 设计 | 视觉设计 | 输出视觉稿与 Design Token；执行框架层基础视觉验收；不以 Demo 临时样式作为验收基准 |
| QA 测试 | 质量验收 | 基于状态契约与状态矩阵编写用例；不基于 Demo 临时样式提 UI Bug |
| 正式 Coding | FE 研发 | Design Token、组件库、ARIA / 键盘导航、六态状态机、真实数据绑定、异常兜底、性能与埋点、视觉还原自查 |

Demo 明确排除：圆角细节、阴影细节、色板、品牌视觉、字号 / 行高微调、图标库最终选型、动效曲线、过渡时长、组件内部私有样式、生产级业务逻辑、接口联调。

基础视觉验收层排除：组件内部状态机、接口联调逻辑、埋点与权限逻辑。

### 响应式断点声明

- `viewport=desktop`（结构画布 ≥ 1200px）：Header 54px；Sidebar 232px + Main 自适应 + Drawer 340px（打开时）。
- `760px–1199px`：Sidebar 可折叠，Main 占满剩余宽度；Drawer 浮层化由正式 Coding / 夹具分别验证。
- `< 760px` 或 `viewport=mobile`：单列结构流 Header → Sidebar 入口 → Main → Drawer → Bottom Nav；FAB 预留安全区域，不遮挡内容或导航。

## 交接契约

### Slot Manifest

页面底部 `Slot Manifest` 从全部结构模板去重生成：

- 槽位名称：`data-slot`
- 所属布局区域：`data-layout-region`
- 可折叠 / 可隐藏：`data-slot-collapsible` / `data-slot-hideable`
- 最小 / 最大尺寸约束：`data-slot-min-size` / `data-slot-max-size`
- 挂载组件标识：`data-component`
- 结构职责契约：`data-slot-contract`
- 重复语义：`data-slot-repeat`

### Component Map

`Component Map` 列为：挂载组件标识、覆盖 Slot、目标组件库组件、核心职责说明。目标组件库列固定为 `TBD — 正式 Coding 接入组件库后锁定`，不提前锁定组件库或视觉实现；职责文本不包含 CSS。

### State Matrix

每个唯一 Slot 都声明六态：`Initial / Loading / Empty / Error / NoPermission / PartialData`，并附 `data-slot-empty-note` 与 `data-slot-error-note`。Demo 只显示 `main.state-outlet` 的粗粒度占位文本，不实现业务状态。

### 夹具对照说明

| 对照项 | 位置 | 用途 |
| --- | --- | --- |
| 基础视觉验收层夹具 | [sandbox/layout-check/index.html](../../../sandbox/layout-check/index.html) | 独立验证夹具，不绑定业务 Coding |
| 静态填充数据 | [fixture-data.json](../../../sandbox/layout-check/fixture-data.json) | 27 个 Slot 的静态内容与 long-content 压力数据 |
| 壳层截图基线 | [baselines/manifest.json](../../../sandbox/layout-check/baselines/manifest.json) | 四组壳层截图、尺寸与 SHA-256 对照 |
| 校验脚本 | [verify.py](../../../sandbox/layout-check/verify.py) | Slot 覆盖、基线文件、离线独立性校验 |

| 交接契约收起态 | Slot Manifest 展开 |
| --- | --- |
| ![Handoff contract](after/skeleton-handoff-contract.png) | ![Handoff manifest](after/skeleton-handoff-manifest.png) |

| 夹具对照说明展开 | State Matrix 展开 |
| --- | --- |
| ![Fixture reference](after/skeleton-fixture-reference.png) | ![State matrix](after/skeleton-state-matrix.png) |

## 流程门禁与防劣化治理

| Gate | 当前状态 | 检查内容 |
| --- | --- | --- |
| Demo 评审准入 | `PASS` | 15 个视图模板 + 2 个 Drawer 模板齐全；关键路径与 URL 恢复可用；Slot 命名通过校验 |
| Demo 交接准出 | `PASS（自动项） / PENDING` | 无内联样式依赖；六态与 Empty / Error 注释完整；待 PM / UI / FE 人工确认边界 |
| 基础视觉验收准入 | `READY` | 27 个 Slot 静态填充与 desktop / compact / mobile 核心断点夹具已提供；待 UI 执行框架层基础视觉验收 |
| Coding 验收准入 | `NOT RUN` | 替换全部辅助线、接入真实 Token、覆盖全量边界态、接入埋点上报由正式 Coding 执行 |

治理规则：

- **版本隔离**：开发版本是开发蓝图，允许槽位预留与未落地状态占位；线上稳定版本是冻结基线，对齐已发布契约；开发版对照契约草案，线上版对照归档快照。
- **生命周期**：Demo 仅在评审期有效；上线后即归档，不维护双份代码。
- **命名与隔离**：独立目录 / 原型分支；禁止直接复制到业务工程，禁止复用 Demo 私有样式，夹具层禁止反向导入业务代码。
- **变更同步**：交互变更先更新契约；视觉变更走 UI 设计稿 / Design Token；壳层调整同步更新夹具；版本升级同步冻结快照。

![Gates and governance](after/skeleton-gates.png)

## 内容层验证夹具

`sandbox/layout-check/` 是基础视觉验收层的独立夹具：

- 静态填充：27 个契约 Slot，数据源为 `sandbox/layout-check/fixture-data.json`。
- 检查项：Slot 覆盖、无横向溢出、长文案截断、折叠对齐、主题切换、断点约束。
- 支持 `desktop / compact / mobile`、`light / dark`、`expanded / collapsed`、`open / closed`、`standard / long` 全组合。
- 浏览器矩阵：`48 / 48` 配置通过；390px 真实窗口下 `doc = 390`、`shellScroll = 360 = shellClient`。
- 静态校验：`python3 sandbox/layout-check/verify.py` PASS — 27 个 Slot、4 个基线、无业务路径与远程依赖。
- 排除：组件内部状态机、接口联调、埋点与权限逻辑。

| Desktop Light | Desktop Dark |
| --- | --- |
| ![Layout check desktop light](../../../sandbox/layout-check/baselines/desktop-light.png) | ![Layout check desktop dark](../../../sandbox/layout-check/baselines/desktop-dark.png) |

| Compact Collapsed | Mobile Long Content |
| --- | --- |
| ![Layout check compact collapsed](../../../sandbox/layout-check/baselines/compact-collapsed.png) | ![Layout check mobile long content](../../../sandbox/layout-check/baselines/mobile-long-content.png) |

## 实现摘要

- `docs/design/kshift-interaction-demo.html`：1775 行静态 HTML（生成后），无外部依赖。
- 固定壳层：Header / Sidebar / Main / Drawer / Mobile Bottom Nav / FAB。
- 结构模板：15 个 Scenario / View 模板 + 2 个 Drawer 模板，共 17 个 `<template>`。
- 静态 Slot 节点：105 个。
- 唯一 `data-slot`：80 个。
- 唯一 `data-component`：77 个。
- HTML 内唯一 `id`：158 个，无重复。
- 默认活动 DOM Slot：33 个（`personal/day`、`drawer=closed`、`state=normal`）。
- Slot Inspector：点击任一 Slot 更新契约信息；默认显示 `main.state-outlet` 契约，不额外高亮。
- 所有 Slot 声明 `Initial,Loading,Empty,Error,NoPermission,PartialData`，并附 Empty / Error 注释。
- 页面底部通过原生 `<details>` 折叠展示断点、Manifest、Component Map、夹具对照、State Matrix、Gate 与治理。
- 内容层夹具：27 个契约 Slot、4 组壳层基线、48 组浏览器配置矩阵。

## 静态结构审计

| 检查 | 实际结果 |
| --- | --- |
| HTMLParser 解析 | PASS |
| Slot 必需属性完整 | PASS — 105/105，缺失 0 |
| 唯一 `id` | PASS — 158 个，重复 0 |
| Slot 前置注释匹配 | PASS — 105/105 |
| 六态声明覆盖 | PASS — 105/105 |
| `data-component` 映射 | PASS — 80/80 Slot 名称覆盖，77/77 组件非空 |
| Slot 跨模板契约冲突 | PASS — 0 |
| 禁止视觉属性词汇 | PASS — `border-radius` / `box-shadow` / `text-shadow` / `gradient` / `backdrop-filter` / `transition` / `animation` 均未出现 |
| 内联 `style` 属性 | PASS — 0 |
| 外部依赖 | PASS — 无 `<svg>` / `<img>` / 外部 `<link>` / `<script src>` / `http(s)://`；仅内联 `data:,` favicon |
| 内联脚本 `node --check` | PASS |

## 浏览器 Smoke

| 检查 | 实际结果 |
| --- | --- |
| 15 个 Scenario / View 模板 | PASS — 15/15，活动根 Slot 与模板一一对应 |
| `window.__kshiftSlotAudit.ok` | PASS — 每次视图 / 状态 / Viewport 切换后均为 `true` |
| 状态占位 `initial / loading / empty / error / no-permission / partial-data` | PASS — 6/6，非 `normal` 时视图模板不挂载 |
| Drawer `closed / detail / editor` | PASS — 3/3 |
| 最小评审链路预设 | PASS — 4/4，点击后五个控件与 URL 同步更新 |
| Slot Inspector | PASS — 默认显示 `main.state-outlet` 契约；点击 `personal.timeline.day-columns` 后显示对应组件、约束与注释 |
| URL 参数恢复 | PASS — 五参数恢复成功 |
| 390px 窄屏 | PASS — `documentElement.scrollWidth = 390 = innerWidth`；`frame.scrollWidth = 360 = clientWidth`；FAB 不遮挡内容或 Bottom Nav |
| 内容层夹具 | PASS — 48/48 配置矩阵；`window.__kshiftLayoutCheck.ok === true`；390px 无溢出 |
| 门禁状态 | PASS — Entry `pass`；Exit `automated-pass-pending-signoff`；Visual `ready-for-basic-visual-verification`；Coding `not-run` |
| 页面运行错误 | PASS — 0 个 `pageerror`；静态服务器 favicon 404 由测试路由隔离 |

## 执行检查

| 检查 | 实际结果 |
| --- | --- |
| `node --check`（Demo + 夹具内联脚本） | PASS |
| `git diff --check` | PASS |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 sandbox/layout-check/verify.py` | PASS — 27 Slot / 4 Shell Baseline / 离线独立 |
| Issue 关系审计（#479） | PASS — 0 errors / 0 warnings |
| Worktree 审计 | PASS — 当前 worktree clean、无未推送 commit、分支可审计 |
| 平台边界检查 | PASS |
| Capability catalog 检查 | PASS — catalog 未变化，PR 使用 N/A + 既有 snapshot |
| Reverse coverage 检查 | PASS |

## 证据边界

- 本证据只证明信息架构、布局分区、Slot 契约、粗粒度状态占位、评审可读性与基础视觉验收夹具的壳层表现。
- 不证明最终视觉、组件内部样式、业务状态机、真实数据绑定、异常兜底、性能指标或埋点。
- 不以 HTML Demo 或夹具替代 Local App、真机、VoiceOver 或生产服务验收。
