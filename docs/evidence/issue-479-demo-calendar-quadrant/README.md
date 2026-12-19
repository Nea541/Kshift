---
slug: /evidence/issue-479-demo-calendar-quadrant
title: Issue #479 — HTML Demo 结构骨架与 Slot 契约
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - Skeleton
  - Layout
  - Slot Contract
  - Responsive Grid
  - Apple HIG
description: 记录将 Kshift HTML Demo 从高保真视觉原型重写为结构骨架、响应式布局分区与 Slot 契约的 Before/After、结构校验和边界模型证据。
---

# Issue #479 — HTML Demo 结构骨架与 Slot 契约

## 结论

PASS（本地静态 Demo 的结构校验与浏览器 Smoke 通过，等待用户验收）。本次按最新边界重写 HTML Demo：

- HTML Demo 只做**骨架、布局分区、组件插槽（Slot）**，不提前锁定视觉细节和组件样式。
- Demo 负责：页面结构、Header / Sidebar / Main / Drawer、响应式栅格、状态切换粗粒度占位、组件命名、挂载点契约（`data-slot`、`id`、注释契约）。
- Demo 不负责：圆角、阴影、色板、字号微调、字体系统、图标库选型、动效曲线、组件内部样式细节、高保真视觉 polish。
- 正式 Coding 负责：Design Token、组件库封装、可访问性（ARIA / Accessibility）、Empty / Loading / Error 边界态、真实数据绑定与生产交互。
- 本次只修改 HTML Demo、设计说明与证据，不修改 Swift、Rust、Proto、FFI 或生产服务。

## Before / After

Before 是上一轮高保真视觉 Demo（commit `bf659cd`），After 是当前结构骨架 Demo。

| Before：高保真 macOS 周视图 | After：桌面结构骨架 |
| --- | --- |
| ![Before rich desktop](before/rich-demo-desktop-week.png) | ![After skeleton desktop](after/skeleton-desktop-personal-day.png) |

| Before：高保真 iPhone 周视图 | After：移动端骨架（纵向结构流） |
| --- | --- |
| ![Before rich mobile week](before/rich-demo-mobile-week.png) | ![After skeleton mobile week](after/skeleton-mobile-personal-week.png) |

| Before：高保真 iPhone 四象限 | After：移动端四象限 2×2 Slot + Drawer |
| --- | --- |
| ![Before rich mobile quadrant](before/rich-demo-mobile-quadrant.png) | ![After skeleton mobile quadrant](after/skeleton-mobile-issues-quadrant-detail.png) |

其他结构证据：

| 桌面四象限 + Editor Drawer | 粗粒度 State Placeholder |
| --- | --- |
| ![Desktop quadrant editor](after/skeleton-desktop-issues-quadrant-editor.png) | ![State loading](after/skeleton-state-loading.png) |

| Demo 边界说明 | Active Slot Registry |
| --- | --- |
| ![Boundary rules](after/skeleton-boundary-rules.png) | ![Slot registry](after/skeleton-slot-registry.png) |

## Demo 边界模型

| 范围 | 负责方 | 具体内容 |
| --- | --- | --- |
| Demo | HTML Demo | 页面骨架、Header / Sidebar / Main / Drawer、移动端 Bottom Nav / FAB、响应式栅格、粗粒度状态占位、Slot 命名与挂载点契约 |
| Demo 明确不负责 | HTML Demo | 圆角、阴影、色板、字号微调、字体系统、图标库、动效曲线、组件内部样式、视觉 polish |
| 正式 Coding | 生产实现 | Design Token、组件库封装、ARIA / Accessibility、Empty / Loading / Error 边界组件、真实数据绑定、生产交互状态 |

## 实现摘要

- 重写 `docs/design/kshift-interaction-demo.html`（785 行，替换此前约 1.2 万行的高保真原型）。
- 仅使用中性线框 CSS：1px 实线/虚线边框、灰度填充、结构网格；没有圆角、阴影、渐变、毛玻璃、图标库、字体系统、动画或过渡。
- 固定的壳层 Slot：
  - `app.root`、`app.header`、`app.sidebar`、`app.main`、`app.drawer`、`app.bottom-nav`、`app.fab`
  - `header.leading / context / actions`
  - `sidebar.workspace / nav / footer`、`mobile.sidebar-drawer`
  - `main.toolbar / state-outlet / content`
  - `toolbar.title / view-switcher / actions`
  - `drawer.header / body / footer`
  - `mobile.bottom-nav.items`
- 模板 Slot（15 个结构模板）：
  - Personal：日 / 三日 / 周 / 月 / 列表
  - People：负荷矩阵 / 时间轴
  - Issues：列表 / 看板 / 日历 / 四象限 / 表格
  - Source Reader / 统一交付工作流 / 统一工单流水线
  - Drawer：detail / editor
- 每个 Slot 都包含：
  - `data-slot`：`<area>[.<group>].<name>`
  - `id="slot-..."`：稳定挂载点 ID
  - `data-slot-kind`：`region | slot | overlay`
  - `data-slot-owner="coding"`
  - `data-slot-contract`：一行结构职责
  - `data-slot-repeat`（按需）：`1 | 3 | 7 | 6x7 | per-row | per-date-group ...`
  - 前置 HTML 注释契约
- 页面底部自动生成 **Active Slot Registry**，列出当前活动 DOM 中每个 Slot 的 `data-slot / id / kind / owner / contract`，并在 `window.__kshiftSlotAudit` 暴露结构校验结果。
- Demo 控件支持 `viewport / scenario / view / drawer / state` 切换与 URL 参数恢复；`state=loading|empty|error` 只显示粗粒度挂载点文本，不实现边界态视觉组件。
- `docs/design/interaction-demo.md` 同步重写为 Demo 边界模型、模板表、Slot 契约与验收流程。

## 结构验证

### 静态结构审计

- HTMLParser：PASS。
- 全文件静态 Slot 元素：105 个；全部具备 `slot-*` ID、允许的 `data-slot-kind`、`owner=coding`、非空 `data-slot-contract` 和匹配的前置注释契约。
- 静态 ID：131 个，全部唯一（含全部模板；活动 DOM 内也无重复 ID）。
- 禁止视觉属性检查：`border-radius`、`box-shadow`、`text-shadow`、`gradient`、`backdrop-filter`、`transition`、`animation` 均未出现。
- 外部依赖检查：无 `<svg>` / `<img>` / `<link>` / `http(s)://` / CDN / 外部字体 / 外部脚本。
- 内联脚本：`node --check` PASS。

### 浏览器 Smoke

| 检查 | 实际结果 |
| --- | --- |
| 15 个 Scenario / View 模板 | PASS — 15/15，活动模板根节点与 Scenario/View 一一对应 |
| Active Slot Registry | PASS — 默认活动 DOM 33 个 Slot；所有模板组合 `window.__kshiftSlotAudit.ok === true` |
| Drawer `closed / detail / editor` | PASS — detail 挂载 `drawer.detail.sections`，editor 挂载 `drawer.editor.form`，closed 无正文 Slot |
| State `normal / loading / empty / error` | PASS — normal 显示模板；loading/empty/error 只显示粗粒度 State Outlet 占位并隐藏模板 |
| Viewport `desktop / mobile` | PASS — desktop 1320px 结构栅格；mobile 390px 纵向结构流；Bottom Nav / FAB 仅移动视口显示 |
| URL 参数恢复 | PASS — `viewport/scenario/view/drawer/state` 五参数同步恢复并重新通过 Slot audit |
| 窄屏 `390×844` | PASS — 文档宽度 390 = viewport 宽度，无横向溢出 |
| 页面运行错误 | PASS — 无 pageerror、无控制台错误 |

## 执行检查

| 检查 | 实际结果 |
| --- | --- |
| HTMLParser + 静态 Slot 契约审计 | PASS |
| 内联脚本 `node --check` | PASS |
| `git diff --check` | PASS |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| Issue 关系审计（#479） | PASS — 0 errors / 0 warnings |

## 证据边界

- 本证据只证明 HTML Demo 的结构分区与 Slot 契约，不证明最终视觉、组件样式、可访问性或生产实现。
- 圆角、阴影、色板、字号、图标、动效、组件内部样式、ARIA、Empty / Loading / Error 与真实数据绑定均由正式 Coding 负责，不在本 Demo 中提前锁定。
- 生产数据模型与实现继续由 #474 / #476 / #477 / #478 跟踪。
