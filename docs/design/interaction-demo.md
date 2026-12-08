---
slug: /design/interaction-demo
title: Kshift 全局交互可行性 Demo
type: design
status: review
updated: "2026-12-08"
owner: "@wyz541"
keywords:
  - Interaction
  - Demo
  - Acceptance
  - macOS
  - iOS
  - Windows
description: 说明 Kshift 全局交互可行性 Demo 的使用方式、覆盖场景、验收记录和维护边界。
---

# Kshift 全局交互可行性 Demo

> 结论：该 Demo 是交互改动的共同参照物，用于在实现前和 PR 评审前验证布局、状态、平台差异和恢复路径。它不是生产实现，也不替代 Local App、真机、VoiceOver 或生产服务证据。

## 1. 权威与关系

- 交互规则权威：[KS-UI](../specs/ui.md)
- 视觉方向：[Kshift iOS 视觉方向](ios-visual-direction.md)
- 长期讨论：[Discussion #321](https://github.com/wyz541/Kshift/discussions/321)
- 跟踪 Feature：[#322](https://github.com/wyz541/Kshift/issues/322)
- 交付 Task：[#323](https://github.com/wyz541/Kshift/issues/323)
- Acceptance：[#324](https://github.com/wyz541/Kshift/issues/324)

Demo 不新增规则。Demo 与 Active Spec 冲突时，以 Active Spec 为准，并修复 Demo。

## 2. 打开方式

在仓库根目录启动本地静态服务器：

```bash
python3 -m http.server 8766 --bind 127.0.0.1
```

打开：

```text
http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html
```

页面不加载 CDN、字体、图片或网络 API。验收记录保存在浏览器 `localStorage` 的 `kshift-interaction-demo-v1` 键中。
页面不加载 CDN、字体、图片或网络 API。验收记录保存在浏览器 `localStorage` 的 `kshift-interaction-demo-v1` 键中。

### 2.1 GitHub Pages 托管入口

静态 Demo 同时托管到 GitHub Pages，作为整体视觉交互架构与功能验收的统一入口：

- 验收入口：<https://wyz541.github.io/Kshift/>
- Demo 直达：<https://wyz541.github.io/Kshift/kshift-interaction-demo.html>
- 发布工作流：`.github/workflows/interaction-demo-pages.yml`

根路径 `index.html` 会自动跳转到交互 Demo。`main` 上 `docs/design/**` 变化后自动发布；需要验证未合并分支时，可手动运行 `Interaction demo Pages` workflow 并从指定分支部署。

GitHub Pages 只保存静态 fixture、交互状态和本地验收记录。它不接入生产服务，也不替代 Local App、真机、VoiceOver 或真实事务证据。

## 3. 可分享的初始状态

URL 参数用于把验收现场直接恢复到指定状态。

| 参数 | 值 | 作用 |
| --- | --- | --- |
| `platform` | `macos`、`iphone`、`windows` | 切换平台布局 |
| `theme` | `light`、`dark` | 切换亮色或深色 |
| `object` | `people`、`issues` | 选择左侧业务对象 |
| `mode` | `people`、`peopleTimeline`、`workList`、`board`、`calendar`、`table` | 选择当前对象的展示形态 |
| `view` | 同上 | 兼容旧链接；建议新链接使用 `object` + `mode` |
| `sidebar` | `collapsed` | 以折叠侧边栏状态打开 |
| `text` | `large`、`xxxl` | 模拟大字号和超大字号 |
| `motion` | `reduce` | 模拟减少动态 |
| `offline` | `1` | 模拟离线快照 |
| `overlay` | `source`、`workflow`、`preview`、`conflict`、`new-task`、`adjudication` | 直接打开关键浮层 |
| `acceptance` | `open` | 打开验收清单 |

示例：

```text
?platform=iphone&object=issues&mode=workList&text=xxxl&theme=dark
?platform=windows&object=issues&mode=board&text=large
?object=people&mode=peopleTimeline&sidebar=collapsed
?overlay=workflow&theme=dark
?overlay=adjudication
?overlay=conflict&acceptance=open
```

## 4. 正交导航与折叠兜底

Demo 采用两层正交导航：

1. **左侧业务对象层**：人员排期、需求工单，以及 Source Reader、交付驾驶舱、项目审计等上下文工具。
2. **顶部展示形态层**：人员排期提供“负荷矩阵 / 时间轴”；需求工单提供“列表 / 看板 / 日历 / 表格”。

侧边栏展开时，顶部不重复显示业务对象选择器。侧边栏收起时，顶部自动出现当前业务对象下拉框，确保专注模式仍能完整切换导航。

联动规则：

- 点击团队成员会过滤当前主画布，并在工具栏显示可清除的成员条件。
- 全局“新建”提供“新建需求工单”和“新增排期任务”两个入口。
- 需求工单和人员排期共享负责人、开始日期和截止日期。
- 将待排池事项拖入人员/日期单元格，或编辑工单日期后，需求视图与排期视图同步更新。

## 4. 覆盖场景

| 场景 | 可执行交互 | 重点检查 |
| --- | --- | --- |
| Workspace 外壳 | 项目 Tabs、业务对象切换、侧边栏折叠、顶部形态切换、新建菜单 | 两层导航不重复、折叠兜底、项目身份 |
| 人员排期 | 负荷矩阵、时间轴、周期导航、成员过滤、待排池拖拽 | 自然日期、人员联动、排期与工单共享字段 |
| 需求工单 | 列表 / 看板 / 日历 / 表格、搜索筛选、打开任务 | 同一数据多视角、项目隔离、空结果恢复 |
| 双向联动 | 工单编辑起止日期或拖拽排期 | 负责人/日期同步、单一事实源、恢复路径 |
| 任务编辑 | 新建、编辑、保存、取消、模拟冲突 | 草稿保护、冲突恢复、离线禁用 |
| Source Reader | 查看 GitHub 原文、Kshift 上下文、模拟过期和刷新 | 来源分区、新鲜度、只读边界 |
| 统一交付工作流 | Preview、确认、未知结果、查询原回执 | 单一命令身份、不重复写回、恢复路径 |
| 外部事实裁决 | GitHub 自由操作、规则版本、豁免、Blocker/Warning、Developer/MCP 投影 | 事实与有效阶段分离、unknown/stale 不 Compliant、规则不静默改写存量、投影同绑定 |
| 验收清单 | 标记通过/问题/阻塞、填写备注、导出 | 本地持久化、证据边界、可复核输出 |

## 4.1 外部事实裁决工作台

`?overlay=adjudication` 打开三层裁决场景：

1. **GitHub Fact Plane**：只展示 provider 可观察事实；Agent 修改 Issue、补充评论、关联 PR 只增加 observed fact。
2. **Kshift Adjudication Plane**：分开显示 GitHub surface、推断节点、有效阶段、Compliance、Blocker、Warning 和 Next conditions。
3. **Developer / MCP Projection Plane**：Developer UI 与 MCP JSON 绑定同一 facts revision 和 ruleset version。

该场景额外演示：

- 字段契约、文本契约、跨实体契约、时序契约和 freshness 失败。
- unknown/stale 事实不允许显示 Compliant。
- Blocker/Warning 筛选、规则版本切换、显式重裁决和 advisory waiver。
- 规则版本更新不会静默改写存量裁决。
- 主工单锚点、孤儿实体、多主冲突和循环引用的隔离状态。

## 5. 建议验收流程

1. 从目标 Issue 复制 Demo URL，并把 `platform`、`theme`、`view` 或 `overlay` 固定到待验收状态。
2. 执行改动涉及的主流程，再执行取消、返回、失败和恢复路径。
3. 切换 macOS、iPhone 和 Windows，确认信息层级与操作结果一致。
4. 至少检查亮色、深色和大字号；涉及动效时再检查减少动态。
5. 收起侧边栏，使用顶部业务对象下拉切换人员排期和需求工单；确认两个对象的展示形态按规则变化。
6. 点击团队成员，确认主画布过滤且可从工具栏清除。
7. 在待排池拖动一条事项到人员/日期，再切回需求工单确认起止日期已同步。
8. 用键盘走主要路径，确认焦点可见且没有不可达操作。
9. 在验收清单中逐项选择“通过 / 问题 / 阻塞”，记录证据路径或阻断原因。
10. 导出 JSON，附到 PR 的 `## 验收证据`，并在 Acceptance Issue 汇总真实 App、真机和测试证据。

## 6. 改动前后都要做什么

新增或改变交互时：

- 先在 Discussion #321 记录位置、主任务、状态和影响。
- 用 Demo 演示新增路径及其与现有布局的关系。
- 明确加载、空、正常、保存中、成功、失败、冲突、离线、过期和无权限状态。
- 记录取消、返回、重试和未知结果恢复。
- 对 macOS、iOS 和 Windows 标注一致项与允许差异。
- 更新验收清单，不把未运行的真机项写成通过。
- 进入实现后，在 PR 中附 Local App Before/After 和实际测试证据。

## 7. 维护边界

- Demo 使用 fixture，不接入生产服务、GitHub 或数据库。
- Demo 修改必须保持无外部网络依赖。
- 当 KS-UI 的布局层级、导航、跨平台差异或交互状态发生变化时，同步更新 Demo。
- 纯内部实现、性能修复或不影响可观察交互的改动，可不更新 Demo，但 PR 必须写明原因。
- 长期产品截图、真机验收和发布证据继续进入对应 `docs/evidence/` 目录，不放进 HTML fixture。

## 8. 检查命令

```bash
python3 - <<'PY'
from html.parser import HTMLParser
from pathlib import Path
HTMLParser().feed(Path("docs/design/kshift-interaction-demo.html").read_text())
print("html_parse=PASS")
PY
```

浏览器 smoke 检查至少覆盖：视图切换、任务保存、空结果恢复、Source 过期、Workflow 未知结果恢复、离线禁用和验收记录刷新持久化。
