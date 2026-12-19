---
slug: /design/interaction-demo
title: Kshift HTML Demo 边界契约与 Slot 骨架
type: design
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - Information Architecture
  - Slot Contract
  - Slot Manifest
  - Component Map
  - State Matrix
  - Layout Check Fixture
  - Responsive Grid
description: 定义 Kshift HTML Demo 的信息架构与交互骨架边界、Slot 契约理念、基础视觉验收层、夹具对照、流程门禁与防劣化治理。
---

# Kshift HTML Demo 边界契约与 Slot 骨架

> 结论：`docs/design/kshift-interaction-demo.html` 是信息架构与交互骨架载体，只负责页面壳层、布局分区、组件插槽（Slot）契约、响应式断点、粗粒度状态占位和最小评审链路。它不承担视觉设计定稿、业务状态实现或样式实现；基础视觉验收由独立夹具 `sandbox/layout-check/` 承担，正式 Coding 负责组件库、可访问性、状态机、真实数据与生产实现。

## 1. 权威与关系

- 交互规则先验：[KS-UI](../specs/ui.md)
- 当前交付 Task：[#479](https://github.com/Nea541/Kshift/issues/479)
- 父 Feature：[#473](https://github.com/Nea541/Kshift/issues/473)
- Acceptance：[#478](https://github.com/Nea541/Kshift/issues/478)
- 交付分支：`issue/479-demo-calendar-quadrant`
- 实现文件：[kshift-interaction-demo.html](kshift-interaction-demo.html)
- 内容层验证夹具：[sandbox/layout-check](../../sandbox/layout-check/README.md)
- 交付证据：[issue-479-demo-calendar-quadrant](../evidence/issue-479-demo-calendar-quadrant/README.md)

Demo 不新增产品规则。Demo 的结构、Slot 与状态声明和 Active Spec 冲突时，以 [KS-UI](../specs/ui.md) 为准。本文档约束 Demo 自身的边界、契约、夹具、门禁与劣化治理。

## 2. 打开方式

在仓库根目录启动本地静态服务器：

```bash
python3 -m http.server 8766 --bind 127.0.0.1
```

打开：

```text
http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html
```

页面不加载 CDN、外部字体、图片、网络 API 或第三方脚本，也不需要登录或真实数据。页面结构状态只通过 Demo 控件和 URL 参数表达，不写入生产数据或浏览器持久存储。

### 2.1 GitHub Pages 托管入口

- 验收入口：<https://nea541.github.io/Kshift/>
- Demo 直达：<https://nea541.github.io/Kshift/kshift-interaction-demo.html>
- 内容层夹具：<https://nea541.github.io/Kshift/sandbox/layout-check/>
- 发布工作流：`.github/workflows/interaction-demo-pages.yml`

GitHub Pages 只托管静态结构骨架和 Slot 契约，不连接生产服务，也不替代 Local App、真机、VoiceOver 或正式 UI 验收。

### 2.2 URL 参数

| 参数 | 值 | 说明 |
| --- | --- | --- |
| `viewport` | `desktop`、`mobile` | 切换桌面 / 移动结构画布；真实浏览器宽度小于 760px 时也会回退为单列结构流 |
| `scenario` | `personal`、`people`、`issues`、`source`、`workflow`、`pipeline` | 选择信息架构场景 |
| `view` | 见 3.6 场景模板表 | 选择当前场景的结构模板 |
| `drawer` | `closed`、`detail`、`editor` | 选择 Drawer 插槽内容 |
| `state` | `normal`、`initial`、`loading`、`empty`、`error`、`no-permission`、`partial-data` | 切换粗粒度状态挂载点占位 |

示例：

```text
?viewport=desktop&scenario=personal&view=week&drawer=closed&state=normal
?viewport=desktop&scenario=issues&view=quadrant&drawer=editor&state=normal
?viewport=mobile&scenario=personal&view=week&drawer=detail&state=normal
?viewport=desktop&scenario=issues&view=board&drawer=closed&state=empty
```

## 3. Demo 边界模型

### 3.1 核心定位

#### 载体职责

- **信息架构载体**：表达页面、区域、分组、对象关系与信息层级。
- **交互骨架载体**：表达可走通的主流程、视图切换、抽屉挂载与粗粒度状态出口。

#### 布局分区理念

- **空间拓扑独立**：Header / Sidebar / Main / Drawer 的空间关系独立于具体业务内容。
- **壳层定义空间规则**：壳层负责划分区域、约束宽度、溢出与响应式回退；内容不得反向决定壳层结构。

#### 组件插槽契约理念

- **控制反转**：壳层只定义槽位，具体渲染内容由内容层决定。
- **关注点分离**：视觉样式独立、业务状态独立，Slot 不同时承担配色、状态机和数据加载。
- **契约式设计**：槽位名稳定、约束规则稳定，支持替换底层实现而不重写壳层。
- **组合优于继承**：通过固定插槽拼装视图变体，减少页面壳层爆炸。
- **协同与治理**：支撑 PM / UE / FE / QA 并行协作，阻断 Demo 样式反噬正式代码。

#### 对齐对象

- **PM**：对齐页面范围、信息架构、主流程与边界。
- **UE**：对齐布局分区、交互骨架、断点与折叠行为。
- **FE**：对齐 Slot 名称、组件映射、状态契约与实现边界。
- **QA**：对齐状态矩阵、边界态覆盖与验收用例。

#### 明确排除职责

- 视觉设计定稿。
- 业务状态实现。
- 样式实现。

### 3.2 目标价值

| 价值类型 | 目标 |
| --- | --- |
| 评审期价值 | 前置暴露交互断点；前置暴露信息层级问题 |
| 协同期价值 | 降低需求评审理解偏差；降低研发落地理解偏差 |
| 质量保障价值 | 防止过时 Demo 样式污染正式代码 |
| 工程效率价值 | 支持前端并行开发；实现组件库解耦 |

### 3.3 角色职责边界

#### Demo 产出方职责

- **角色范围**：PM（交互设计）与 FE 占位开发。
- **页面壳层结构**：Header、Sidebar、Main、Drawer。
- **布局规范**：响应式栅格、断点声明。
- **占位与命名**：状态切换粗粒度占位、组件语义命名。
- **插槽契约**：`data-slot`、挂载点契约、`data-component`、`id`、HTML 注释契约。
- **交互范围**：最小可交互链路，仅用于评审走查。

#### 基础视觉验收层职责

| 维度 | 约定 |
| --- | --- |
| 定位属性 | 独立验证夹具；不绑定业务 Coding |
| 验收范围 | 壳层断点表现、长文案截断、折叠态对齐、基础主题切换 |
| 排除范围 | 组件内部状态机、接口联调逻辑、埋点与权限逻辑 |
| 实现位置 | [sandbox/layout-check](../../sandbox/layout-check/README.md) |

#### Demo 明确排除项

- **视觉细节**：圆角细节、阴影细节、色板、品牌视觉、字号微调、行高微调、图标库最终选型。
- **动效细节**：动效曲线、过渡时长。
- **样式与逻辑**：组件内部私有样式、生产级业务逻辑、接口联调。

#### 正式 Coding 职责

- **执行角色**：FE 研发。
- **规范接入**：Design Token 接入。
- **组件工程**：组件库复用、组件二次封装。
- **可访问性**：ARIA 属性、键盘导航。
- **状态机实现**：`Initial`、`Loading`、`Empty`、`Error`、`NoPermission`、`PartialData`。
- **数据与稳定性**：真实数据绑定、异常兜底。
- **质量与监控**：性能指标接入、埋点上报接入。
- **验收动作**：视觉还原度自查。

#### 协同方职责

| 角色 | 负责 | 排除 |
| --- | --- | --- |
| UI 设计 | 输出视觉稿与 Design Token；执行框架层基础视觉验收 | 不以 Demo 临时样式作为验收依据 |
| QA 测试 | 基于状态契约与状态矩阵编写用例 | 不基于 Demo 临时样式提 UI Bug |

### 3.4 响应式断点声明

| 结构条件 | 壳层布局 | Slot 行为契约 |
| --- | --- | --- |
| `viewport=desktop`（结构画布 ≥ 1200px） | Header 54px；Sidebar 232px + Main 自适应 + Drawer 340px（打开时） | Sidebar / Drawer / Inspector 可折叠、可隐藏；Main 始终保留 |
| `760px–1199px`（桌面紧凑） | Sidebar 保持可折叠；Main 占满剩余宽度 | 低优先级动作由正式 Coding 定义溢出规则；Drawer 由正式 Coding 按浮层承载；Slot 命名与挂载点不变 |
| `< 760px` 或 `viewport=mobile` | 单列结构流：Header → Sidebar 入口 → Main → Drawer → Bottom Nav；FAB 不遮挡 Bottom Nav | Bottom Nav / Drawer 可隐藏；FAB 最小触控 44px；路由与 Slot 契约不变 |

### 3.5 最小可交互链路

Demo 只提供评审走查所需的最小交互：

1. 通过 `Viewport`、`Scenario`、`View`、`Drawer`、`State placeholder` 五个控件切换结构状态。
2. 控件变化后同步写入 URL 参数；刷新或分享 URL 后可恢复同一结构状态。
3. 页面提供四条评审快捷路径：桌面个人周视图、桌面四象限 + Editor、移动个人周视图 + Detail、Desktop Board + Empty 占位。
4. 切换 `Scenario` 时重建 `View` 选项；切换 `State placeholder`（非 `normal`）时只显示 `main.state-outlet` 的粗粒度占位，不提前实现边界态组件。
5. 点击结构预览中的任一 `[data-slot]` 节点，`Slot Inspector` 更新该 Slot 的组件、布局区域、尺寸约束、六态声明、Empty / Error 注释与稳定 ID；默认不额外标记选中态，仅显示 `main.state-outlet` 契约。
6. 页面底部的断点声明、Slot Manifest、Component Map、夹具对照说明、State Matrix、Gate 与治理默认收起，评审时按需展开，避免长表喧宾夺主。

### 3.6 场景模板

| Scenario | View | 结构模板 | 主要布局分区 |
| --- | --- | --- | --- |
| `personal` | `day`、`threeDay`、`week` | `tpl-personal-day`、`tpl-personal-three-day`、`tpl-personal-week` | 时间轴 + 时间刻度 gutter + 日期列 + 时间块出口 + 当前时间标记 + Inspector |
| `personal` | `month` | `tpl-personal-month` | 6×7 月历网格 Slot + Inspector |
| `personal` | `list` | `tpl-personal-list` | 按日期分组列表 Slot + Inspector |
| `people` | `matrix` | `tpl-people-matrix` | 负荷矩阵 + 待排池 + 控制 / 图例侧区 |
| `people` | `timeline` | `tpl-people-timeline` | 时间轴画布 + Inspector |
| `issues` | `list` | `tpl-issues-list` | 列表行 + 底部状态摘要 + Inspector |
| `issues` | `board` | `tpl-issues-board` | 多状态列容器 + 多个列 Slot |
| `issues` | `calendar` | `tpl-issues-calendar` | 月历网格 + 选中日期议程 |
| `issues` | `quadrant` | `tpl-issues-quadrant` | 摘要 + 规则 + Q1–Q4 象限 Slot |
| `issues` | `table` | `tpl-issues-table` | 表头 + 数据行 + 表格底部状态 |
| `source` | `reader` | `tpl-source-reader` | 来源正文 + Kshift 上下文 |
| `workflow` | `stages` | `tpl-workflow-stages` | 左侧当前阶段详情 + 右侧阶段链 |
| `pipeline` | `pipeline` | `tpl-pipeline-pipeline` | 左侧当前节点详情 / 等待区 + 右侧阶段链 |
| `drawer` | `detail` | `tpl-drawer-detail` | 通用详情正文 Slot |
| `drawer` | `editor` | `tpl-drawer-editor` | 通用编辑表单 Slot |

`15` 个 Scenario / View 结构模板与 `2` 个 Drawer 模板共同组成 `17` 个 `<template>` 定义。

### 3.7 可视化表达边界（评审可读性）

本 Demo 采用中性线框表达提升结构可读性，但仍不承担视觉设计定稿：

- 只使用灰度、1px 轮廓、结构线框与占位条，不引入品牌色、圆角、阴影、渐变、毛玻璃、图标库或动效。
- 画布显示语义标签和结构线框；技术 `data-slot` / `id` 不在每个 Slot 表面重复铺开，改为点击后在 `Slot Inspector` 查看。
- 个人时间轴、月历、人员矩阵、看板、四象限、表格、工作流 / 流水线、Drawer 提供结构占位，不代表组件内部设计或最终视觉效果。
- 流程与流水线采用“左侧当前聚焦节点详情 + 右侧阶段链”的结构方向。
- 移动结构流为 FAB 预留安全区域，不覆盖抽屉动作或 Bottom Nav。

## 4. Slot 契约

### 4.1 Slot 必需属性

每个 `[data-slot]` 节点必须同时具备下列属性；任一字段缺失都会让 `window.__kshiftSlotAudit.ok` 变为 `false`。

| 属性 | 语义 |
| --- | --- |
| `data-slot` | Slot 语义名称，格式为 `<area>[.<group>].<name>` |
| `data-component` | 目标组件语义名，用于 [Component Map](#52-component-map) |
| `id` | 稳定挂载点 ID；活动 DOM 与静态定义均不得重复 |
| `data-layout-region` | 所属布局区域：`shell` / `header` / `sidebar` / `main` / `drawer` / `mobile-bottom-nav` / `mobile-fab` |
| `data-slot-kind` | `region`（布局区域）、`slot`（组件挂载点）或 `overlay`（浮层） |
| `data-slot-owner` | 固定为 `coding`，表示正式实现归属 |
| `data-slot-contract` | 一行结构职责说明，不包含 CSS 或视觉细节 |
| `data-slot-collapsible` | `true` / `false`；是否允许折叠 |
| `data-slot-hideable` | `true` / `false`；是否允许隐藏 |
| `data-slot-min-size` | 最小尺寸约束，如 `0px`、`44px`、`180px`、`280px` |
| `data-slot-max-size` | 最大尺寸约束，如 `280px`、`320px`、`420px`、`none` |
| `data-slot-states` | 六态覆盖声明：`Initial,Loading,Empty,Error,NoPermission,PartialData` |
| `data-slot-empty-note` | 空态占位注释：说明该 Slot 自身是否展示空态，或由哪个内部 Slot / Coding 负责 |
| `data-slot-error-note` | 错误态占位注释：说明错误态、重试与异常兜底的归属 |
| `data-slot-repeat`（按需） | 重复语义，如 `per-task`、`6x7`、`per-status-column`、`viewport=desktop|mobile` |

### 4.2 注释契约

每个 Slot 节点前必须有一条 HTML 注释，包含 `data-slot`、`data-component`、`id`、`kind`、`region`、`collapsible`、`hideable`、`states` 和 `owner=coding`：

```html
<!-- slot contract | data-slot=app.main | data-component=AppMain | id=slot-app-main | kind=region | region=main | collapsible=false | hideable=false | states=Initial,Loading,Empty,Error,NoPermission,PartialData | owner=coding -->
```

### 4.3 当前契约规模

| 指标 | 当前结果 |
| --- | --- |
| HTML 行数 | `1775` 行 |
| 静态 Slot 节点 | `105` 个 |
| 唯一 `data-slot` 名称 | `80` 个 |
| 唯一 `data-component` 名称 | `77` 个 |
| 结构模板 | `17` 个（15 个视图 + 2 个 Drawer） |
| HTML 文件内唯一 `id` | `158` 个，无重复 |
| 默认活动 DOM Slot | `33` 个（`personal/day`、`drawer=closed`、`state=normal`） |
| 六态声明覆盖 | `105 / 105` |
| Slot 注释覆盖 | `105 / 105` |
| 内联 `style` 属性 | `0` |
| 外部资源 / CDN / 图标库依赖 | `0` |
| 内容层夹具覆盖 Slot | `27` 个（`sandbox/layout-check`） |

## 5. 交付与交接契约

页面底部“交付与交接契约”区由 Demo JS 从活动 DOM 与全部结构模板自动生成，并暴露 `window.__kshiftSlotAudit` 供评审和自动化走查读取。

### 5.1 Slot Manifest

Slot Manifest 由静态 Slot 定义按 `data-slot` 去重生成，每行包含：

- 槽位名称：`data-slot`。
- 所属布局区域：`data-layout-region`。
- 可折叠 / 可隐藏：`data-slot-collapsible` / `data-slot-hideable`。
- 最小 / 最大尺寸约束：`data-slot-min-size` / `data-slot-max-size`。
- 挂载组件标识：`data-component`。
- 结构职责契约：`data-slot-contract`。
- 重复语义：`data-slot-repeat`。

### 5.2 Component Map

Component Map 列定义：

| 列 | 说明 |
| --- | --- |
| 挂载组件标识 | Slot 上的 `data-component` 语义组件名 |
| 覆盖 Slot | 使用该 `data-component` 的全部 Slot 名称 |
| 目标组件库组件 | Demo 阶段固定为 `TBD — 正式 Coding 接入组件库后锁定`；Demo 不锁定组件库选型 |
| 核心职责说明 | 来自 Slot 契约的结构职责文本，不包含 CSS、圆角、阴影、色板或动效 |

### 5.3 State Matrix

所有 Slot 都声明完整六态覆盖。Demo 只展示 `main.state-outlet` 的粗粒度占位文本；边界态组件由正式 Coding 在 Slot 内实现。

| 边界态 | Demo 中的表现 | 正式 Coding 负责 |
| --- | --- | --- |
| `Initial` | 显示 `main.state-outlet` 粗粒度占位；视图模板不挂载 | 初始态、焦点与可访问语义 |
| `Loading` | 显示粗粒度占位；视图模板不挂载 | 加载组件、进度反馈与无障碍播报 |
| `Empty` | 显示粗粒度占位；视图模板不挂载 | 空态组件、说明文案与恢复入口 |
| `Error` | 显示粗粒度占位；视图模板不挂载 | 错误态、重试与异常兜底 |
| `NoPermission` | 显示粗粒度占位；视图模板不挂载 | 权限说明与可用下一步 |
| `PartialData` | 显示粗粒度占位；视图模板不挂载 | 可用数据子集、降级提示与同步 / 重试路径 |

State Matrix 表为每个唯一 `data-slot` 生成一行，列出六态声明、`data-slot-empty-note` 与 `data-slot-error-note`。被标记为布局壳层的节点不自行承载空态 / 错误态，但仍在矩阵中说明由内部 content slot 或 `main.state-outlet` 接管。

### 5.4 夹具对照说明

| 对照项 | 位置 | 说明 |
| --- | --- | --- |
| 基础视觉验收层夹具 | [sandbox/layout-check](../../sandbox/layout-check/README.md) | 独立验证夹具，不绑定业务 Coding |
| 静态填充数据 | [fixture-data.json](../../sandbox/layout-check/fixture-data.json) | 27 个 Slot 的静态内容与 long-content 压力数据 |
| 壳层截图基线 | [baselines](../../sandbox/layout-check/baselines/manifest.json) | 桌面浅色 / 深色、紧凑折叠、移动长内容四组基线 |
| 校验脚本 | [verify.py](../../sandbox/layout-check/verify.py) | 校验 Slot 覆盖、基线文件、摘要、尺寸与离线独立性 |
| 排除范围 | `sandbox/layout-check/README.md` | 组件内部状态机、接口联调、埋点与权限逻辑不在夹具范围 |

## 6. 流程门禁

### 6.1 Demo 评审准入 Gate

- 主流程页面齐全：15 个 Scenario / View 模板与 2 个 Drawer 模板均存在。
- 关键操作路径可走通：五个控件与四条评审快捷路径均可用，且 URL 参数可恢复。
- Slot 命名无歧义：静态定义与活动 DOM 均通过属性、ID、注释与组件映射校验。

### 6.2 Demo 交接准出 Gate

- 移除临时内联样式依赖：Slot / 组件节点不得存在 `style` 属性；页面不依赖外部样式库。
- 关键状态注释已补全：所有 Slot 声明六态，并补充 Empty / Error 占位注释。
- 三方确认边界：PM / UI / FE 完成人工签核；Demo JS 不代替人工确认。

### 6.3 基础视觉验收准入 Gate

- 完成槽位静态填充：`sandbox/layout-check/fixture-data.json` 覆盖 27 个契约 Slot。
- 覆盖核心视口断点：desktop / compact / mobile 三组夹具配置与截图基线。
- 执行框架层基础视觉验收：壳层断点、长文案截断、折叠态对齐、基础主题切换。

### 6.4 Coding 验收准入 Gate

- 已替换全部 Wireframe 辅助线。
- 已接入真实 Design Token。
- 已覆盖全量边界态。
- 已接入埋点上报。

以上四项由正式 Coding 在目标平台实测。当前 Demo 阶段状态固定为 `NOT RUN`，Demo 不宣称通过。

### 6.5 当前门禁状态

| Gate | 当前状态 | 说明 |
| --- | --- | --- |
| Demo 评审准入 | `PASS` | 自动检查通过 |
| Demo 交接准出 | `PASS（自动项） / PENDING` | 内联样式与状态注释检查通过；待 PM / UI / FE 人工确认 |
| 基础视觉验收准入 | `READY` | 夹具静态填充与三组核心断点基线已提供；待 UI 执行框架层基础视觉验收 |
| Coding 验收准入 | `NOT RUN` | 正式 Coding 阶段执行；不在 Demo 中宣称通过 |

## 7. 防劣化与治理

### 7.1 版本隔离机制

| 版本 | 定位 | 规则 |
| --- | --- | --- |
| 开发版本 | 开发蓝图，承载演进预期 | 允许槽位预留、允许未落地状态占位 |
| 线上稳定版本 | 冻结基线 | 对齐已发布契约，禁止引入未评审变更 |
| 版本映射规则 | 契约映射 | 开发版对照契约草案；线上版对照归档快照 |

### 7.2 生命周期限制

- Demo 仅在评审期有效；上线后即归档，不维护双份代码。
- 正式 Coding 只消费契约，不复制 Demo 的 HTML 标记或临时 CSS。
- 归档后如交互变更，先更新本文与 Slot 契约，再走正式实现流程。

### 7.3 命名与隔离

- Demo 存放在 `docs/design/`，或独立原型分支；禁止直接 `copy-paste` 到业务工程。
- 禁止复用 Demo 私有样式；夹具层禁止反向导入业务代码。
- `data-slot`、`data-component`、`id` 与六态名称保持稳定，避免评审结论无法映射到实现。
- 目标组件库映射在正式 Coding 接入后锁定；Demo 不提前选型。

### 7.4 变更同步

- 交互变更先更新本文、Slot Manifest 与 State Matrix，再更新 HTML Demo。
- 壳层调整同步更新 `sandbox/layout-check` 夹具和壳层截图基线。
- 版本升级同步更新冻结快照；视觉变更只走 UI 设计稿 + Design Token 通道。
- 任何契约更新后重新运行 Slot 静态审计、`node --check`、夹具校验与 Playwright Smoke。

## 8. 基础视觉验收层：sandbox/layout-check

`sandbox/layout-check/` 是独立内容层验证夹具，用于在无业务代码依赖的情况下验证壳层基础视觉行为。

### 8.1 夹具职责

- 消费 `contract.slotNames` 与 `fixture-data.json` 静态填充数据。
- 验证 desktop / compact / mobile 三个核心断点。
- 验证单行截断、多行 clamp、侧边栏折叠、分组折叠态与抽屉开合。
- 验证 light / dark 基础主题。
- 提供壳层截图基线与 `window.__kshiftLayoutCheck` 检查结果。

### 8.2 排除职责

- 不实现组件内部状态机。
- 不做接口联调、埋点或权限逻辑。
- 不导入业务代码、不复用 Demo 私有样式。
- 不替代 UI 视觉稿或正式 Design Token。

### 8.3 本地运行与校验

```bash
python3 -m http.server 8766 --bind 127.0.0.1
python3 sandbox/layout-check/verify.py
```

夹具地址：

```text
http://127.0.0.1:8766/sandbox/layout-check/
```

## 9. 验证与验收

本地检查命令：

```bash
./scripts/check-r0.sh
python3 sandbox/layout-check/verify.py
python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 479
git diff --check
```

交接时必须同时满足：

- `./scripts/check-r0.sh` PASS。
- Demo Slot 静态审计 PASS：105 个静态 Slot 属性、ID、六态声明和注释完整；无重复 ID；无禁止视觉属性与外部依赖。
- 内容层夹具校验 PASS：27 个契约 Slot 全部覆盖；四个 Shell 基线 PNG 尺寸与 SHA-256 一致；离线且不依赖业务代码。
- Playwright Smoke PASS：Demo 15 个视图、6 个边界态、3 个 Drawer、4 条快捷路径、URL 恢复、Slot Inspector 与 390px 窄屏；夹具 48 组配置组合通过。
- PM / UI / FE 完成边界人工签核；UI 执行框架层基础视觉验收。

## 10. 边界与未覆盖

- 本 Demo 只证明信息架构、布局分区、Slot 契约、粗粒度状态占位和最小评审链路。
- 内容层夹具只证明壳层断点、长文案截断、折叠态对齐与基础主题切换，不证明业务组件视觉或生产交互。
- 不证明最终视觉、圆角、阴影、色板、字体、图标库、动效或组件私有样式。
- 不证明 ARIA / 键盘导航、业务状态机、真实数据绑定、异常兜底、性能指标或埋点。
- 不以 HTML Demo 或夹具替代 Local App、真机、VoiceOver 或生产服务验收。
