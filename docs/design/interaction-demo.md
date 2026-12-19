---
slug: /design/interaction-demo
title: Kshift 布局骨架与 Slot 契约 Demo
type: design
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
description: 定义 Kshift HTML 交互 Demo 的结构骨架边界：Demo 只负责页面结构、布局分区、组件插槽与粗粒度状态占位，不锁定视觉细节和组件样式。
---

# Kshift 布局骨架与 Slot 契约 Demo

> 结论：`docs/design/kshift-interaction-demo.html` 只做“骨架、布局分区和组件插槽（Slot）”，用于对齐交互与信息架构，不提前锁死视觉细节和组件样式。正式 Coding 负责 Design Token、组件库封装、可访问性（ARIA）、边界态与真实数据绑定。

## 1. 权威与关系

- 交互规则先验：[KS-UI](../specs/ui.md)
- 当前交付 Task：[#479](https://github.com/Nea541/Kshift/issues/479)
- 父 Feature：[#473](https://github.com/Nea541/Kshift/issues/473)
- Acceptance：[#478](https://github.com/Nea541/Kshift/issues/478)
- 交付分支：`issue/479-demo-calendar-quadrant`
- 实现文件：[kshift-interaction-demo.html](kshift-interaction-demo.html)

Demo 不新增产品规则；Demo 与 Active Spec 冲突时以 Active Spec 为准。Demo 的职责边界由本文件约束。

## 2. 打开方式

在仓库根目录启动本地静态服务器：

```bash
python3 -m http.server 8766 --bind 127.0.0.1
```

打开：

```text
http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html
```

页面不加载 CDN、外部字体、图片或网络 API，也不需要登录或真实数据。页面结构状态只通过 Demo 控件和 URL 参数表达，不写入生产数据或浏览器持久存储。

### 2.1 GitHub Pages 托管入口

- 验收入口：<https://nea541.github.io/Kshift/>
- Demo 直达：<https://nea541.github.io/Kshift/kshift-interaction-demo.html>
- 发布工作流：`.github/workflows/interaction-demo-pages.yml`

GitHub Pages 只托管静态结构骨架和 Slot 契约，不连接生产服务，也不替代 Local App、真机或正式 UI 验收。

### 2.2 URL 参数

| 参数 | 值 | 说明 |
| --- | --- | --- |
| `viewport` | `desktop`、`mobile` | 切换桌面 / 移动响应式结构 |
| `scenario` | `personal`、`people`、`issues`、`source`、`workflow`、`pipeline` | 选择信息架构场景 |
| `view` | 见 3.3 场景模板表 | 选择当前场景的结构模板 |
| `drawer` | `closed`、`detail`、`editor` | 选择 Drawer 插槽内容 |
| `state` | `normal`、`loading`、`empty`、`error` | 切换粗粒度状态挂载点占位 |

示例：

```text
?viewport=desktop&scenario=personal&view=week&drawer=closed&state=normal
?viewport=mobile&scenario=personal&view=week&drawer=closed&state=normal
?viewport=desktop&scenario=issues&view=quadrant&drawer=editor&state=loading
?viewport=mobile&scenario=issues&view=quadrant&drawer=detail&state=normal
```

## 3. Demo 边界模型

### 3.1 核心定位

- 骨架
- 布局分区
- 组件插槽（Slot）
- 不锁定视觉细节
- 不锁定组件样式

### 3.2 职责边界

| 范围 | 负责方 | 内容 |
| --- | --- | --- |
| Demo | HTML Demo | 页面结构；Header / Sidebar / Main / Drawer；响应式栅格；状态切换粗粒度占位；组件命名；挂载点契约（`data-slot`、`id`、注释契约） |
| Demo 明确不负责 | HTML Demo | 圆角、阴影、色板、字号微调、字体系统、图标库选型、动效曲线、组件内部样式细节、高保真视觉 polish |
| 正式 Coding | SwiftUI / AppKit / UIKit / Windows 实现 | Design Token、组件库封装、可访问性（ARIA / Accessibility）、边界态（Empty / Loading / Error）、真实数据绑定与生产交互状态 |

### 3.3 场景模板

| Scenario | View | 结构模板 | 主要布局分区 |
| --- | --- | --- | --- |
| `personal` | `day`、`threeDay`、`week` | `tpl-personal-day`、`tpl-personal-three-day`、`tpl-personal-week` | 时间轴 + 时间刻度 gutter + 日期列 + 时间块出口 + 当前时间标记 + Inspector |
| `personal` | `month` | `tpl-personal-month` | 6×7 月历网格 Slot + Inspector |
| `personal` | `list` | `tpl-personal-list` | 按日期分组列表 Slot + Inspector |
| `people` | `matrix` | `tpl-people-matrix` | 负荷矩阵 + 待排池 + 控制/图例侧区 |
| `people` | `timeline` | `tpl-people-timeline` | 时间轴画布 + Inspector |
| `issues` | `list` | `tpl-issues-list` | 列表行 + 底部状态摘要 + Inspector |
| `issues` | `board` | `tpl-issues-board` | 多状态列容器 + 多个列 Slot |
| `issues` | `calendar` | `tpl-issues-calendar` | 月历网格 + 选中日期议程 |
| `issues` | `quadrant` | `tpl-issues-quadrant` | 摘要 + 规则 + Q1–Q4 象限 Slot |
| `issues` | `table` | `tpl-issues-table` | 表头 + 数据行 + 表格底部状态 |
| `source` | `reader` | `tpl-source-reader` | 来源正文 + Kshift 上下文 |
| `workflow` | `stages` | `tpl-workflow-stages` | 阶段链 + 当前阶段详情 |
| `pipeline` | `pipeline` | `tpl-pipeline-pipeline` | 流水线阶段链 + 当前节点详情/等待区 |
| Drawer | `detail` | `tpl-drawer-detail` | Drawer header / 正文 sections / footer |
| Drawer | `editor` | `tpl-drawer-editor` | Drawer header / editor form / footer |

### 3.4 Slot 契约

每个挂载点必须同时满足：

```html
<!-- slot contract | data-slot=area.group.name | id=slot-area-group-name | kind=region|slot|overlay | owner=coding -->
<div
  id="slot-area-group-name"
  data-slot="area.group.name"
  data-slot-kind="slot"
  data-slot-owner="coding"
  data-slot-contract="该挂载点的结构职责与边界"
  data-slot-repeat="optional-repeat-contract">
</div>
```

命名约定：

- `data-slot`：`<area>[.<group>].<name>`，表达结构职责，不表达最终组件视觉。
- `id`：稳定 `slot-<kebab-name>`，便于自动化挂载和证据引用。
- `data-slot-kind`：`region`（布局区域）、`slot`（组件挂载点）、`overlay`（Drawer / FAB 等浮层挂载点）。
- `data-slot-owner`：固定为 `coding`，表示最终组件、样式和交互由正式 Coding 接手。
- `data-slot-contract`：一行描述挂载点负责的结构职责。
- `data-slot-repeat`：可选，用于声明重复实例契约（如 `1`、`3`、`7`、`6x7`、`per-row`、`per-date-group`）。
- HTML 注释契约：每个主要 Slot 前附一行注释，与机器可读属性保持同步。

### 3.5 状态切换粗粒度占位

`main.state-outlet` 是结构层面的状态出口：

- `normal`：显示当前视图模板的 Slot 结构。
- `loading` / `empty` / `error`：只替换为一行结构占位文本，隐藏当前模板；不绘制 Spinner、空态插画、错误组件或任何边界态视觉。
- Empty / Loading / Error 的组件结构、文案、动效、可访问性由正式 Coding 负责。

### 3.6 响应式栅格

- `viewport=desktop`：Header 横跨顶部；Sidebar / Main / Drawer 形成桌面主栅格；移动端 Bottom Nav 与 FAB 不显示。
- `viewport=mobile`：Sidebar 在结构上折叠为移动导航抽屉入口；Main 与 Drawer 纵向流动；Bottom Nav 与 FAB 显示。
- 移动视口保持布局分区完整可读，不为了视觉仿真引入设备外壳、品牌色或装饰性材质。
- Demo 只声明分区与栅格关系，最终断点、原生适配和布局性能由正式 Coding 实现。

## 4. Slot Registry 与结构校验

页面底部自动生成 **Active Slot Registry**，列出当前活动 DOM 中所有 Slot 的 `data-slot`、`id`、`kind`、`owner`、`contract`，并执行以下结构校验：

- 每个活动 Slot 同时具有 `id`、`data-slot`、`data-slot-kind`、`data-slot-owner`、`data-slot-contract`。
- 活动 DOM 内无重复 `id`。
- 切换 Scenario / View / Drawer / Viewport / State 后 Registry 自动更新。
- 校验结果同步写入 `window.__kshiftSlotAudit`，供自动化测试读取。

## 5. 验收流程

1. 打开默认 URL，确认顶部显示边界说明、控件与结构骨架。
2. 切换 `viewport=desktop|mobile`，确认 Header / Sidebar / Main / Drawer / Bottom Nav / FAB 的分区关系变化。
3. 依次切换 Personal、People、Issues、Source、Workflow、Pipeline 的结构模板，确认模板只包含线框占位与 Slot 契约。
4. 切换 Drawer `closed / detail / editor`，确认 Drawer 正文 Slot 只在打开时出现。
5. 切换 `state=normal|loading|empty|error`，确认只出现粗粒度状态挂载点占位，不出现自定义 Empty / Loading / Error 组件。
6. 检查 Active Slot Registry 与 `window.__kshiftSlotAudit`：无缺失契约、无重复 `id`。
7. 确认页面无外部网络依赖、无视觉 Design Token / 圆角 / 阴影 / 色板 / 图标库 / 动效实现。

## 6. 维护边界

- HTML Demo 只用中性线框 CSS 表达结构；禁止引入产品色板、圆角、阴影、渐变、毛玻璃、图标库、字体系统或动效曲线。
- 新增结构模板时，必须同时增加模板 Slot、注释契约、Slot Registry 可发现的 `data-slot` 与稳定 `id`。
- Demo 不接入生产服务、真实数据、持久化状态或登录态。
- 视觉细节、边界态组件、ARIA、真实数据绑定与生产实现属于正式 Coding；Demo 通过 Slot 契约表达挂载位置，不代替实现。
- 长期视觉 / 真机 / 发布证据进入对应 `docs/evidence/`，不放入 HTML Demo。

## 7. 检查命令

```bash
python3 - <<'PY'
from html.parser import HTMLParser
from pathlib import Path
HTMLParser().feed(Path("docs/design/kshift-interaction-demo.html").read_text())
print("html_parse=PASS")
PY

node --check <(python3 - <<'PY'
import re
from pathlib import Path
text = Path("docs/design/kshift-interaction-demo.html").read_text()
print(re.search(r"<script>(.*?)</script>", text, re.S).group(1))
PY
)
```

浏览器 Smoke 至少覆盖：桌面 / 移动视口、全部 Scenario / View、Drawer 状态、四类粗粒度状态占位、URL 参数恢复与 Active Slot Registry。
