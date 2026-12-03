---
slug: /evidence/acceptance-197/ux-signoff
title: "#197 人工 UX 签核决策包"
type: report
status: review
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - UX signoff
  - UI-WIN-001
  - UI-WIN-004
  - Windows
  - macOS
description: 将 #197 尚需真人判断的跨平台 UI 差异整理成可逐项勾选、可审计的 UX 签核决策包；不代表验收通过。
---

# #197 人工 UX 签核决策包

> **结论：`human_signoff = NOT RUN`。** 本文件只准备决策材料，不能由 AI、CUA、AX、截图、CI 或本工作树代替 UX 负责人签核；不判 #197 PASS。#197 与父 Feature #194 保持 **Open / Blocked**；#173 已决定 Windows **Preview-only**，本包不改变 Stable、签名或分发范围。

## 1. 使用边界

- 工作流第 3 页要求 Merge、CD Build 后的真实 UX 终态验收；本包是签核前的输入，不是验收结果。
- [KS-UI](../../../specs/ui.md#21-windows-parity-边界) 的 `UI-WIN-001` 要求信息架构、层级、状态/优先级色和交互结果对齐；`UI-WIN-004` 只允许窗口 chrome、菜单、文件对话框、DPI 缩放和字体回退；`UI-WIN-005` 要求 1280×800 与 150% 证据；`QA-UI-008` 要求 Windows Preview 通过 `UI-WIN-001`–`005`。本包不满足或替代这些门禁。
- 自动化可确认“有哪些控件、窗口多大、任务计数、是否发生滚动、图片/哈希是否完整”；不能确认“层级是否合理、文字是否清晰、差异是否可接受”。
- 现有 Windows 和 macOS 证据不是同一精确 fixture，也不是同一精确二进制。它们支持结构比较，不支持逐像素或数据完全等价结论。
- 真人必须在一个固定、可追溯、两平台使用同一 fixture 的已合并构建上实跑，并把实际使用的 EXE/App 哈希写回本页。下面的冻结身份用于复核已有证据，不等于替代本次签核构建。
- 当前文档基线 `4bc7497` 相对 macOS 证据基线 `e62cea5` 只新增文档、验收脚本和部署就绪代码；真人仍须对届时合并后的实际 macOS/Windows 工件重新运行并记录哈希，不能沿用上表身份替签。

## 2. 冻结证据与构建身份

| 用途 | 平台 | 版本 / 构建 | 工件与哈希 | 范围 |
| --- | --- | --- | --- | --- |
| 本决策包基线 | 文档 | `origin/main@4bc7497fb6534f1fa3f6cbd9ab9dc115d8e420e0` | 本 PR 的 `Part of #197` | 只新增验收文档、校验脚本；无产品代码。 |
| Windows 结构证据 | Windows 11 Pro ARM64 / x86-64 Release | `48cfe2ed48d385974de4ef42c43b929a8e2b84a4`；150% / 144 DPI；1280×800 DIPs | [run 46997659441 / artifact 15668373628](https://github.com/wyz541/Kshift/actions/runs/46997659441/artifacts/15668373628)；EXE `150c69575d69c1d0a2bf2e8c687a2af5f38e2d897e89fc7a99a6f3225854b9aa` | #277 最终候选的 Board/Calendar/Table/Editor、语义色、导航；不是合并后 UX 实跑。 |
| Windows 合并后产品 CI | Windows x86-64 | `43b40271ceafd4781267a93f738dd0ff33ed8282` | [run 47007576004 / artifact 15674225937](https://github.com/wyz541/Kshift/actions/runs/47007576004/artifacts/15674225937)；EXE `12c782b43f772bb1147f1ef715b5a2b373f84d7b7121b4d98952da78022dbd7a` | 原生 CI、manifest 和 smoke 成功；未做 #197 UX 实机采集。 |
| macOS 结构证据 | macOS 27.0.1 / Apple M1 Max | `e62cea5d835244470107259a7d93a09cb0c75168`；1280×800 logical，2× | 原构建 executable `6fd05f5d29c0a8b9b4104e6d16c124a2ac6b1542c1f1c2e3c9dfc1669df2d949`；唯一 ad-hoc 副本 `23905b11e26d63110ae7014733754f2e66f429a38eafc5e35c7b56354ec63cc9` | 五视图、导航、筛选、搜索、编辑器和 AX；软件输入，不是人工 UX 签核。 |

### 2.1 Fixture

| 平台 | Fixture | 关键事实 |
| --- | --- | --- |
| Windows 证据 | 隔离 TLS / PostgreSQL 18.7；R25 parity clone 与 R1 Havana project | 150% / 144 DPI；输入为 guest software pointer；部分交互与 DB 只读前后相同。 |
| macOS 证据 | 仓库 `live_ui_fixture` 等价数据；独立 PostgreSQL 18.6 | Alpha R5、`Pacific/Kiritimati`；Beta R3、`America/Los_Angeles`；`KSHIFT_NOW=2026-11-14T10:30:00Z`；选中项目日 `2026-11-15`；只读前后 JSON 与规范化 SQL 一致。 |
| 真人签核 | **必须新建或固定同一 fixture** | 两端必须使用相同项目、任务、成员、状态、优先级、负责人、自然日期和项目时区；记录 fixture ID、seed/revision 和可丢弃性。 |

### 2.2 选中截图哈希

完整清单还会由 `scripts/check_ux_signoff.py` 校验现有 `SHA256SUMS`；下表是决策包直接引用的原图。

| ID | 平台 / 文件 | 尺寸 | SHA-256 |
| --- | --- | --- | --- |
| WIN-BOARD | [Windows Board](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-board.png) | 1920×1200 | `1c24bd27ec94b74cdab64eebc4c5bceb38f5dc69ec5e44b0dde3ecbd864b04d6` |
| WIN-CALENDAR | [Windows Calendar](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-calendar.png) | 1920×1200 | `7ce87952a79f68b88d597ae160b3ba65509243ae720beebcfbe22ecb8ab8bb7a` |
| WIN-TABLE | [Windows Table](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-table.png) | 1920×1200 | `64a2f6499697203ac6dea9c4c0d0e0f66730d29843524cbcdd3718500669e91b` |
| WIN-EDITOR | [Windows Editor](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-editor.png) | 1920×1200 | `b1be02d4e2d4a24aa001c51d31af42303ed3673c50f7cea1fa3875263a2d5283` |
| MAC-BOARD | [macOS Board](../macos/screenshots/board.jpg) | 2560×1600 | `92715cced40e6fee73e5af292a13cbc21ae5f95022fc62d5af381e1e41730b21` |
| MAC-CALENDAR | [macOS Calendar](../macos/screenshots/calendar.jpg) | 2560×1600 | `c0403365cd1c8206d505d3a8c04ceab091f096ae7ccd835a21aee7990baaa2bd` |
| MAC-CALENDAR-DETAILS | [macOS Calendar details](../macos/screenshots/calendar-day-details.jpg) | 2560×1600 | `3a9690700bb9af54dba93927eaa54f1af1fbcf125c81ba4b0200f7b2077b2072` |
| MAC-TABLE | [macOS Table](../macos/screenshots/table.jpg) | 2560×1600 | `652b7a19b770efb43a24abdc31bbe84a8b8832450112f4fc982b286959ba090f` |
| MAC-EDITOR | [macOS Editor](../macos/screenshots/editor.jpg) | 2560×1600 | `9d67000726112756e298c9904c79a8a0697da54bf4d6c5cb256fe9f7429a4bf5` |

## 3. 决策矩阵

每一行只列真人必须作出的判断。`通过` 表示现有产品呈现满足 KS-UI；`修复` 表示需要新的 UX 修复 PR；`另案决策` 表示现有 Active Spec 不能直接裁决，必须先建立 Research 或 Task Issue 并更新规则，不能把该选项当作隐式豁免。

| ID | 平台 | 必须由 UX 决定的问题 | 通过 | 修复 | 另案决策 |
| --- | --- | --- | --- | --- | --- |
| D01 | Windows / macOS | 信息架构、布局层级及 1280×800 / 150% 下的无裁切、层级和文字清晰度是否符合 `UI-WIN-001`？ | [ ] | [ ] | [ ] |
| D02 | Windows / macOS | Windows 是否需要与 macOS 同等的 Board 汇总和每列新增入口？ | [ ] | [ ] | [ ] |
| D03 | Windows / macOS | Calendar 日详情必须首屏可见，还是位于月历下方并滚动可接受？ | [ ] | [ ] | [ ] |
| D04 | Windows / macOS | Table 长负责人的省略/截断是否仍可读，是否需要 tooltip、换行、加宽或修复？ | [ ] | [ ] | [ ] |
| D05 | Windows / macOS | Windows 的单一计划日期和未显示标签，相对 macOS 的开始/截止日期、标签、Markdown 源码/预览，是否满足共享任务编辑语义？ | [ ] | [ ] | [ ] |
| D06 | Windows / macOS | Blocked 琥珀、Done 绿、P2 蓝以及文字/圆点等非颜色提示，在真实任务组合中是否清晰一致？ | [ ] | [ ] | [ ] |
| D07 | Windows / macOS | 已观察到的哪些差异属于 `UI-WIN-004` 明确允许集；哪些必须修复，哪些需要另案决策？ | [ ] | [ ] | [ ] |

## 4. 逐项决策卡

### D01 — 信息架构、布局层级与最终呈现

- **事实证据：** [Windows 100% 五视图](../../windows-views/2026-12-01-github-windows-vm/README.md#screenshot-inspection) · [Windows 150% 五视图候选](../../windows-views/2026-12-03-utm-win11-48cfe2e/README.md#planner-controls-and-no-write-fence) · [五视图结构对照](../../windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#five-surface-comparison-ui-win-001004) · [macOS 运行时结果](../macos/README.md#运行时结果)。
- **Windows / macOS 对照：** 两端都有 Schedule、Board、Calendar、Table、Editor；macOS 运行时显示左侧工作区侧栏和顶部视图切换，Windows 归档显示顶部切换。窗口 chrome、菜单差异可进入 `UI-WIN-004`，导航层级和密度本身仍需判断。
- **允许的自动结论：** 五视图存在、任务语义样例、窗口几何、截图尺寸和导航路径可运行；不能自动签“无裁切、层级正确、文字清晰”。
- **必须由 UX 决定：** 最终信息架构和层级是否符合 `UI-WIN-001`，观察到的不一致是否只属于 `UI-WIN-004` 的明确允许项。
- **签核：** `通过 [ ]` `修复 [ ]` `另案决策 [ ]`；理由 / 后续 Issue：________________。

### D02 — Board 汇总与每列新增入口

- **事实证据：** [macOS Board](../macos/screenshots/board.jpg) · [macOS AX](../macos/ax/board.ax.txt) · [Windows Board](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-board.png)。
- **Windows / macOS 对照：** macOS 明确显示顶部 `3/1/1/33%` 汇总和每列“添加任务”；Windows 当前归档显示列计数与卡片，未显示这两组入口。
- **允许的自动结论：** 两端均按负责人分列、显示卡片和状态；不能判断 Windows 的入口缺失是不是可接受差异。
- **必须由 UX 决定：** Windows 是否必须提供同等汇总和每列新增入口；该差异是否超出 `UI-WIN-004`。
- **签核：** `通过 [ ]` `修复 [ ]` `另案决策 [ ]`；理由 / 后续 Issue：________________。

### D03 — Calendar 日详情首屏可见性与滚动

- **事实证据：** [macOS Calendar](../macos/screenshots/calendar.jpg) · [macOS 日详情](../macos/screenshots/calendar-day-details.jpg) · [macOS AX](../macos/ax/calendar-day-details.ax.txt) · [Windows Calendar](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-calendar.png)。
- **Windows / macOS 对照：** 两端都把选中自然日详情放在月历下方；macOS 在 1280×800 首屏看不到日详情，需要一次滚动；Windows 150% 归档在同一窗口看到列表。
- **允许的自动结论：** 位置相同、滚动是否发生、滚动后任务可见；不能判断首屏可见性是否为硬质量要求。
- **必须由 UX 决定：** 日详情是否必须首屏可见，还是下方滚动可接受；滚动后的层级和可读性是否符合 `UI-WIN-001`。
- **签核：** `通过 [ ]` `修复 [ ]` `另案决策 [ ]`；理由 / 后续 Issue：________________。

### D04 — Table 长负责人省略/截断

- **事实证据：** [macOS Table](../macos/screenshots/table.jpg) · [macOS AX](../macos/ax/table.ax.txt) · [Windows Table](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-table.png) · [历史同 fixture 对照](../../windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#five-surface-comparison-ui-win-001004)。
- **Windows / macOS 对照：** macOS 视觉使用省略号，AX 保留完整负责人名；Windows 归档的多负责人文本在列边界处截断并挤靠日期。
- **允许的自动结论：** 文件可解码、六个具名列顺序、视觉是否有省略/截断、AX 是否保留全名；不能确认可读性。
- **必须由 UX 决定：** 当前省略/截断是否足以读取负责人；是否需要 tooltip、换行、加宽、行高或其他修复。
- **签核：** `通过 [ ]` `修复 [ ]` `另案决策 [ ]`；理由 / 后续 Issue：________________。

### D05 — Editor 日期、标签与内容字段

- **事实证据：** [macOS Editor](../macos/screenshots/editor.jpg) · [macOS AX](../macos/ax/editor.ax.txt) · [Windows Editor](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-editor.png) · [历史同 fixture 对照](../../windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#five-surface-comparison-ui-win-001004)。
- **Windows / macOS 对照：** 两端分别从 Table 打开标题相同、字段结构可比的任务（不是同一数据库记录），都有标题、状态、优先级、负责人、说明和保存/关闭；macOS 运行时显示独立开始/截止日期、标签和 Markdown 源码/预览，Windows 当前归档只显示一个计划日期且未显示标签。
- **允许的自动结论：** 控件存在、开始日期为 `nil`、截止日期、标签/AX 可读；不能判断字段组成差异是否合规。
- **必须由 UX 决定：** 这些字段和呈现是否满足共享任务编辑语义；若不属于 `UI-WIN-004` 允许项，是否需要修复或另案改变范围。
- **签核：** `通过 [ ]` `修复 [ ]` `另案决策 [ ]`；理由 / 后续 Issue：________________。

### D06 — 语义色与非颜色提示

- **事实证据：** [Windows 语义色和筛选](../../windows-views/2026-12-03-utm-win11-48cfe2e/README.md#planner-controls-and-no-write-fence) · [macOS Board](../macos/screenshots/board.jpg) · [macOS 日详情 AX](../macos/ax/calendar-day-details.ax.txt) · [macOS Table AX](../macos/ax/table.ax.txt)。
- **Windows / macOS 对照：** 两端在已测 Board/Calendar/Table 场景中显示 Blocked 琥珀、Done 绿、P2 蓝，并保留文字或圆点等非颜色提示；未做完整任务组合、深浅色、大字号和高对比矩阵。
- **允许的自动结论：** 样例颜色值、文字/圆点存在和截图可复核；不能代替完整视觉判断。
- **必须由 UX 决定：** 语义色与非颜色提示在真实任务组合和最终布局中是否清晰、一致，是否符合 `UI-WIN-001`。
- **签核：** `通过 [ ]` `修复 [ ]` `另案决策 [ ]`；理由 / 后续 Issue：________________。

### D07 — `UI-WIN-004` 允许的平台差异

- **事实证据：** [KS-UI `UI-WIN-001`–`UI-WIN-005`](../../../specs/ui.md#21-windows-parity-边界) · [Windows / macOS 事实差异](../macos/README.md#ui-win-001--004-事实对照) · [Windows 证据索引](../../windows-views/README.md#196-evidence-acceptance)。
- **Windows / macOS 对照：** 规格字面只允许窗口 chrome、菜单、文件对话框、DPI 缩放和字体回退。Board 汇总/入口、Calendar 首屏可见性、Table 长字段、Editor 字段组成均不能由自动化直接归入允许集。
- **允许的自动结论：** 允许项清单和已观察差异存在；不能把“未签核”写成“允许差异”，也不能把 `另案决策` 当成已批准例外。
- **必须由 UX 决定：** 每个观察到的差异属于通过、修复还是另案决策；另案项必须记录新的 Research/Task Issue 和 Active Spec 更新路径。
- **签核：** `通过 [ ]` `修复 [ ]` `另案决策 [ ]`；理由 / 后续 Issue：________________。

## 5. 真人签核记录

本段必须由真人填写；CI 只校验字段和证据文件，不代替判断。

| 字段 | 填写 |
| --- | --- |
| Signer role | UX owner / approved UX designee |
| Name or handle | ________________ |
| Signed at (ISO 8601) | ________________ |
| Evidence owner / follow-up owner | ________________ |
| Target decision deadline | ________________ |
| Windows EXE SHA-256 actually run | ________________ |
| macOS App executable SHA-256 actually run | ________________ |
| Fixture ID / seed / revisions | ________________ |
| OS / display / scale | ________________ |
| D01 | `通过 / 修复 / 另案决策` + 理由 |
| D02 | `通过 / 修复 / 另案决策` + 理由 |
| D03 | `通过 / 修复 / 另案决策` + 理由 |
| D04 | `通过 / 修复 / 另案决策` + 理由 |
| D05 | `通过 / 修复 / 另案决策` + 理由 |
| D06 | `通过 / 修复 / 另案决策` + 理由 |
| D07 | `通过 / 修复 / 另案决策` + 理由 |
| Signature / linked sign-off record | ________________ |

**真人必须执行：** 在合并后的 Windows 与 macOS 构建上使用同一 fixture，按 D01–D07 实跑并观察；记录实际 EXE/App 哈希、平台、窗口尺寸、缩放、fixture、截图/日志和每项结论。若任一项为“修复”，回到对应修复 Issue；若为“另案决策”，先建立 Research/Task Issue，不能直接关闭 #197。

## 6. 自动校验

```bash
python3 scripts/check_ux_signoff.py
```

校验器只检查本决策包引用的文档和 JSON 可解析、JPEG/PNG 签名和尺寸、`SHA256SUMS` 完整性、截图选择哈希及 `NOT RUN / Open / Blocked / Preview-only` 边界。它不会填写签核，也不会把任何自动结论升级为 UX PASS。

相关文件：[机器可读 manifest](manifest.json) · [证据文件清单](evidence-inventory.json) · [本包 SHA-256](SHA256SUMS) · [macOS 证据入口](../macos/README.md) · [Windows 证据索引](../../windows-views/README.md) · [原 Acceptance 记录](../README.md)。

## 7. 当前状态

| 项目 | 状态 |
| --- | --- |
| 人工 UX 签核 | **NOT RUN** |
| #197 | **Open / Blocked** |
| #194 | **Open / Blocked** |
| Windows 发布范围 | **Preview-only**；不是 Stable，不授予签名或分发批准 |
| 本包结论 | 仅准备签核调查；不代表产品回归，也不代表验收通过 |
