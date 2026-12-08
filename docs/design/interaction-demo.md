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

## 3. 可分享的初始状态

URL 参数用于把验收现场直接恢复到指定状态。

| 参数 | 值 | 作用 |
| --- | --- | --- |
| `platform` | `macos`、`iphone`、`windows` | 切换平台布局 |
| `theme` | `light`、`dark` | 切换亮色或深色 |
| `view` | `people`、`workList`、`board`、`calendar`、`table` | 打开指定规划视图 |
| `text` | `large`、`xxxl` | 模拟大字号和超大字号 |
| `motion` | `reduce` | 模拟减少动态 |
| `offline` | `1` | 模拟离线快照 |
| `overlay` | `source`、`workflow`、`preview`、`conflict`、`new-task` | 直接打开关键浮层 |
| `acceptance` | `open` | 打开验收清单 |

示例：

```text
?platform=iphone&view=workList&text=xxxl&theme=dark
?platform=windows&view=board&text=large
?overlay=workflow&theme=dark
?overlay=conflict&acceptance=open
```

## 4. 覆盖场景

| 场景 | 可执行交互 | 重点检查 |
| --- | --- | --- |
| Workspace 外壳 | 项目 Tabs、侧栏、视图入口、新建任务 | 项目身份、唯一入口、导航层级 |
| 人员排期 | 切换周导航、查看人员与日期任务 | 自然日期、人员行、任务状态不只靠颜色 |
| 工作列表 | 搜索、状态/来源筛选、父子层级、打开任务 | 项目隔离、空结果恢复、层级可读 |
| 看板 | 按状态查看卡片、打开任务 | 列分组、状态语义、焦点与选择 |
| 日历 | 查看跨日期任务、日期导航 | 自然日期、事件可辨认、溢出处理 |
| 表格 | 查看密集字段、键盘行入口 | 排序/筛选结果、焦点、信息密度 |
| 任务编辑 | 新建、编辑、保存、取消、模拟冲突 | 草稿保护、冲突恢复、离线禁用 |
| Source Reader | 查看 GitHub 原文、Kshift 上下文、模拟过期和刷新 | 来源分区、新鲜度、只读边界 |
| 统一交付工作流 | Preview、确认、未知结果、查询原回执 | 单一命令身份、不重复写回、恢复路径 |
| 验收清单 | 标记通过/问题/阻塞、填写备注、导出 | 本地持久化、证据边界、可复核输出 |

## 5. 建议验收流程

1. 从目标 Issue 复制 Demo URL，并把 `platform`、`theme`、`view` 或 `overlay` 固定到待验收状态。
2. 执行改动涉及的主流程，再执行取消、返回、失败和恢复路径。
3. 切换 macOS、iPhone 和 Windows，确认信息层级与操作结果一致。
4. 至少检查亮色、深色和大字号；涉及动效时再检查减少动态。
5. 用键盘走主要路径，确认焦点可见且没有不可达操作。
6. 在验收清单中逐项选择“通过 / 问题 / 阻塞”，记录证据路径或阻断原因。
7. 导出 JSON，附到 PR 的 `## 验收证据`，并在 Acceptance Issue 汇总真实 App、真机和测试证据。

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
