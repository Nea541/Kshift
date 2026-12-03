---
slug: /evidence/acceptance-197
title: "Windows 客户端补齐终态验收（#197）"
type: report
status: review
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - 验收
  - Preview
  - 跨平台
  - DPI
description: 区分 Windows 分项交付证据、终态 UX 验收与 Stable 决策，并记录 Issue 197 的阻断条件。
---

# Windows 客户端补齐终态验收（#197）

**2026-12-03：建议 BLOCKED，不给整体验收 PASS。** `UI-WIN-005` 的布局和缩放**取证通过**；Board、Calendar、Table 的已测数据与交互样例可复核。**合并后的真实 UI 尚未完成人工 UX 终验**；现有静态图、文本和分项测试不能确认 `UI-WIN-001` / `004`，也不足以签核原矩阵的布局和文字可读性。这是证据与签核未齐，不是确认当前 main 发生产品回归。

## 范围与前置条件

- [#197 Acceptance](https://github.com/wyz541/Kshift/issues/197)，父 Feature [#194](https://github.com/wyz541/Kshift/issues/194)。本次仅复核、归档和交接；不实现产品变更。12 月 3 日用 GitHub 原生关系复核：#195、#196、#266、#271、#273、#275、#277、#278 八个 `blocked_by` 均已关闭；#197 仍 Open，Project `Blocked`。旧的“等待 #196 关闭”不再是阻断理由。
- **明示的通过条件：** #197 的 2026-11-30 原始正文（GitHub 编辑历史）要求 Board 对齐 `UI-WIN-001`、1280×800「无裁切、层级正确」、150%「DPI 缩放正确、文字清晰」；#194 的交付范围明确纳入 `UI-WIN-001`–`004`。[KS-UI](../../specs/ui.md) `001` 要求信息架构、层级、状态/优先级色和交互结果对齐，`004` 限定可接受差异，`QA-UI-008` 要求 Preview 通过 `001`–`005`。`005` 的取证和标注未运行项不豁免上述产品标准。
- **终态签核：** [工作流图第 3 页](../../workflow.drawio)设合并和 CD Build 后的 UX 终态验收；[工作流镜像](../../workflow.md)明确由 UX 对合并后的真实 UI 结果验收，PR 截图或 AI 不能代替。需要补跑能判定上述未决项的实际操作；没有把实体 Windows 设备、额外设置组合或「全部历史测试必须在同一个 EXE 上串跑」列成额外硬门禁。
- 验收基线为 `origin/main` **`99468340072c52b851d9b3e28d57e2e0dccb893b`**（[#263](https://github.com/wyz541/Kshift/pull/263) 归档合入）。前置 PR 已合入：[#267](https://github.com/wyz541/Kshift/pull/267) `e6ab175`、[#274](https://github.com/wyz541/Kshift/pull/274) `aa7eafe`、[#272](https://github.com/wyz541/Kshift/pull/272) `b4bf06f`、[#276](https://github.com/wyz541/Kshift/pull/276) `15fa9c7`、[#279](https://github.com/wyz541/Kshift/pull/279) `538417b`。#278 是 macOS 取证（[#281](https://github.com/wyz541/Kshift/pull/281)），不是修复；macOS 日期播报问题由 [#280/#282](../macos-project-date-280/README.md) 独立修复并取证，对应 main 祖先 `43b4027`。
- [#196 关闭时的 PASS](https://github.com/wyz541/Kshift/issues/196#issuecomment-7364398647)仅限其[截图与逐项证据清单](../windows-views/README.md#196-evidence-acceptance)。关闭记录汇总不同构建的分项通过；具体构建以各原图、日志和清单为准，不把汇总解释为一个 EXE 已重跑所有场景。#196 的可交互 VM 符合该事项前置条件，不是实体 Windows PC 或物理人手操作。

## 验收矩阵

这里的“样例通过”指已归档场景经静态复核可以支持该结果；不是本轮重跑，也不等于整项门禁通过。

| 场景 | 步骤与预期 | 实际及证据 | 判定 |
| --- | --- | --- | --- |
| Board 数据与状态 | 等价 fixture、日期、负责人栏；核对卡片、计数、状态/优先级 | Alpha Project R25，11 月 15 日，Admin/Noah/未分配计数 **1/1/0**，`Alpha done task` / `Alpha review task` 的映射一致。旧 Windows 红色 Blocked 不算通过；`48cfe2e` 三视图复验为琥珀色 Blocked、绿色 Done、蓝色 P2，仍有文字/圆点。见[五视图对照](../windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#five-surface-comparison-ui-win-001004)、[#277 最终候选](../windows-views/2026-12-03-utm-win11-48cfe2e/README.md#planner-controls-and-no-write-fence)。 | **样例通过**；完整布局/控件与颜色矩阵未签核。 |
| Calendar 数据 | 选同一天，比较计数、日期、任务与顺序 | R25 选中 2026-11-15：两条任务，Review → Done；macOS 图显示选中日与计数，日详情由 AX 补齐。Schedule 的 Havana 七列和周桶验证是另外一项，不能用来证明 Calendar 跨日覆盖。 | **样例通过**；其他日期、月份切换与交互全量未运行。 |
| Table 数据、排序和激活 | 比对同 fixture 行、状态、优先级、筛选/标题排序与打开目标 | [配对](../windows-views/2026-12-03-utm-win11-macos-1359734/README.md#badges-filter-sorting-and-editor)与 [Windows 最终候选](../windows-views/2026-12-03-utm-win11-48cfe2e/README.md#planner-controls-and-no-write-fence)显示标题序列 `Alpha done` → `Alpha review` → `Different remote title…` → `Monday only` → `Spans boundary`，Blocked 留两行，打开 `Alpha review` 后无写入。更早 R25 三行对照可见长负责人名称挤靠日期；版本呈现也不同。 | **样例通过**；其他排序、长文本、横纵滚动和完整焦点顺序未签核。 |
| 1280×800 布局 | 核对五个客户区无裁切、布局层级正确，不能只测外框尺寸 | [100% 原图](../windows-views/2026-12-01-github-windows-vm/README.md#screenshot-inspection) **5/5**，1280×800 px / DIPs，96 DPI。五个前台画面与元数据尺寸匹配；历史 Schedule 行统计碰分隔线，属于存档中的布局观察，不是新的 main 失败。 | **PASS（取证）**；产品内裁切与布局层级未签核。 |
| 150% 缩放 | 确认 DPI 缩放正确及文字清晰；系统 150%、窗口 144 DPI、客户区 1280×800 DIPs | [83587f0 原图](../windows-views/2026-12-02-utm-win11-ime-83587f0/README.md#primary-views-at-150--144-dpi) **5/5**，1920×1200 px、前台、客户区在工作区内且样点属于窗口。历史含任务栏的一组不计入。两组主图来自不同 build/环境/fixture，不能作为逐像素 Before/After。 | **PASS（DPI 与取证）**；长文本和较窄区域的文字可读性未签核。 |
| 改派及冲突 | 普通改派/清空只改负责人；拒绝陈旧提交；刷新保留草稿；重试不覆盖他人字段 | [822344c](../windows-views/2026-12-02-utm-win11-ime-822344c/README.md)软件指针改派 Noah 后清至未分配，TLS R5→6→7；[ec9a47e](../windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#concurrent-board-reassignment--pass-for-disjoint-fields)在服务器先改描述时由 Noah 拖至 Admin、刷新重试，DB 确认两项都保留。[24cfd18 五例](../windows-views/2026-12-03-utm-win11-conflict-24cfd18/README.md)、[829d212 两客户端 TLS](../windows-views/2026-12-03-utm-win11-integrated-829d212/README.md#live-two-client-conflict-smoke--pass)支持字段合并；[#275 `8c85b06`](../windows-views/2026-12-03-utm-win11-conflict-focus-8c85b06/README.md)有完整提示、焦点保留与 DB 复验。旧 `83587f0` 的字段覆盖及 `829d212` 提示裁切是修复前现象。 | **样例通过**；物理拖放、对同一负责人集合的并发拖放和合并后串跑未运行。 |
| 键盘与 IME | 方向键移动焦点、Enter 打开该任务；Pinyin 提交/取消不串写 | [829d212](../windows-views/2026-12-03-utm-win11-integrated-829d212/README.md)表格多行 Tab/Down/Up/Enter 与首尾滚出视口后焦点恢复；[83587f0](../windows-views/2026-12-02-utm-win11-ime-83587f0/README.md)编辑器和搜索的 Space、`1`、Esc 六例通过，软件指针从搜索转入正确任务且不串入预编辑。 | **样例通过**；非实体键盘、完整焦点顺序或 Windows 辅助技术终验。 |
| 搜索和筛选 | 查询与筛选跨视图保留；结果及打开任务与 macOS 一致 | [ec9a47e](../windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#windows-host-key-search-persistence--pass-for-the-tested-path)宿主逐键提交 `review`、来宾启用 Blocked，Board→Calendar→Table 均只留 `Alpha review task`，macOS 同条件同结果；Enter 打开该任务。历史 `roadmap` 静态图不能证明键序。 | **样例通过**；组合筛选、清除恢复和完整真实输入未做人工终验。 |
| 人工 UX 终验 | 同一合并后产品基线、同 fixture；真实运行两端，核对布局层级、滚动、焦点、可读性与交互 | 本轮独立静态复核五组 Windows/macOS 对照和十张尺寸主图；没有 UX 负责人在同一基线实跑签核。 | **NOT RUN（阻断）**。 |
| Stable 评估输入 | 交给签名/通道决策，不用 UI 结果代替签名 | 本报告是 [#173](https://github.com/wyz541/Kshift/issues/173) 决策及后续重新评估的输入；明确结论是“UI 分项证据可用、终验未过、Windows 保持 Preview-only”。 | **已明确交接；不适用签名批准**。 |

## UI-WIN-001–005 判定

| 规则 | 判定与边界 |
| --- | --- |
| `UI-WIN-001` 信息架构、层级、状态与优先级、交互 | **部分证实；未签核。** 等价 fixture 的数据/部分交互和 #277 周首、语义色样例有支持。macOS Board 的汇总、侧栏与每列添加入口、Schedule 周/月及密度控制、Editor 的起止日期/标签/Markdown 预览与 Windows 当前证据所示不同；不是配色修复可自动消除的差异。 |
| `UI-WIN-002` 内容区纯色，不模拟玻璃 | **样例通过。** 已审暗色 Windows 原图中是纯色底板，未见自绘玻璃；不声称测量全部 WCAG 对比，也未运行不同外观和辅助显示模式。 |
| `UI-WIN-003` 任务语义与 FFI 投影 | **样例通过。** 共同查询/FFI fixture、相同任务数据、真实 TLS/PostgreSQL 只读写后核对及原生 CI 支持已测数据和写边界；不是全 FFI 或所有冲突组合的证明。 |
| `UI-WIN-004` 仅允许 chrome、菜单、文件对话框、DPI 和字体回退差异 | **未证实符合。** 原生窗口差异可接受；Board/Editor 功能入口、Calendar 详情位置、Table 长字段可读性不能自动算成这些例外。#278 证明早期 macOS 编辑器裁切是采集范围问题，但旧 VoiceOver 错日是真问题；#282 的独立修复不构成本次两端终验。如终验仍有超出允许范围的差异，另开修复或走决策/Spec 流程，不在本 Acceptance 追认。 |
| `UI-WIN-005` 布局与缩放截图、标注未运行项 | **PASS（原图与几何）**。两组各五张；不把档案完整性、无窗口遮挡或历史截图视作人工可用性结论。 |

## macOS 合并后补充证据（2026-12-03）

- [macOS 终态验收证据](macos/README.md) 已为当前 `origin/main` `e62cea5d835244470107259a7d93a09cb0c75168` 补齐独立构建、唯一 bundle、1280×800 五视图、排期导航、搜索/筛选、编辑器、AX 和前后只读 DB 对照。
- 该轮结论为**客观证据已补、仍待人工 UX 签核**。Board 汇总/每列新增、Calendar 日详情首屏可见性、Editor 字段组成及 Table 长负责人呈现是已记录事实差异，未自行判定为 `UI-WIN-004` 允许差异，也不把自动化输入冒充 UX 签核。

## 来源、复算与 CI

- 100%：GitHub 交互式 Windows Server 2025 x64 build 26100，[run 46641432716 / artifact 15485574554](https://github.com/wyz541/Kshift/actions/runs/46641432716/artifacts/15485574554)，实际 checkout `4e825a115ad48d59830d6e705ed9c59a5ba7146d`，session 2，1440×900 显示，只读 Launch Room。150%：UTM Windows 11 Pro ARM64 build 26300，session 1，2560×1440 显示运行 x86-64 Release；原图/交互分别来自固定构建，部分 Alpha R25/Havana R1 等价 fixture 通过隔离 TLS/PostgreSQL 18.7。配对 macOS `1359734` 及较早 R25 对照不是同一 Windows 二进制。未在 #197 重新连接测试库或执行写入。
- 从 main 跟踪文件复算 `windows-views` 的 **20 份 `SHA256SUMS`、807/807 条 SHA-256**。按实际编码验证并完整解码 **291/291** 个 `.png` 路径：264 是 PNG，27 个历史 macOS 对照实际为 JPEG（仅可用于静态观察，不按无损像素证据使用）；两组 Windows 主图全部是真 PNG。逐帧核对像素、DIP、窗口 DPI 与前台/工作区元数据。哈希证明字节完整；截图背景、非遮挡与动作含义仍以对应元数据和日志为准。
- 独立下载 GitHub Actions 的 `windows-client-exe` 后对 EXE 本体 `shasum -a 256`：

| 来源 | EXE SHA-256 | 本次能确认什么 |
| --- | --- | --- |
| [`83587f0` / run 46902843757 / artifact 15618895881](https://github.com/wyz541/Kshift/actions/runs/46902843757/artifacts/15618895881) | `e77bedecf332787e60586baca47ebd9c24b072e30c93d5aae5be22818cab8d34` | 匹配五张 150% 主图元数据及 #267 Release 记录。 |
| [`48cfe2e` / run 46997659441 / artifact 15668373628](https://github.com/wyz541/Kshift/actions/runs/46997659441/artifacts/15668373628) | `150c69575d69c1d0a2bf2e8c687a2af5f38e2d897e89fc7a99a6f3225854b9aa` | 匹配 #277 最后一次 Windows 候选复验，非合并后 EXE。 |
| [`43b4027` / main run 47007576004 / artifact 15674225937](https://github.com/wyz541/Kshift/actions/runs/47007576004/artifacts/15674225937) | `12c782b43f772bb1147f1ef715b5a2b373f84d7b7121b4d98952da78022dbd7a` | 合并后 Windows 原生 CI 成功；EXE 与候选字节不同，未做 #197 实机 UX。 |

- Git tree 比对：`43b4027..9946834` 只改 `docs/evidence/windows-views/`。`48cfe2e`、`538417b`、`9946834` 的 `crates/kshift-windows-gpui` tree 相同，但这不是跨构建的二进制身份或交互等价证明。[Windows CI 47007576004](https://github.com/wyz541/Kshift/actions/runs/47007576004) 的 SHA 是 `43b4027`，原生构建和 manifest 成功，日志 EXE 哈希与独立下载一致；Windows model 33/33、FFI 16/16、GPUI 38/38，Schedule 周首和启动/保存/冲突 smoke 成功。`9946834` 只触发 [Operations CI 47010797279](https://github.com/wyz541/Kshift/actions/runs/47010797279)，两个 job 成功；Windows workflow 路径过滤没有触发新 Windows run。两者都不是发布、签名或 UX 签核。

## 解阻与 Stable 交接

1. 请 UX 负责人用可交互 Windows 和 macOS，固定同一已合并产品基线、可追溯 EXE/应用哈希和同一 TLS fixture，分别在 1280×800 DIPs 的 100% 与 150% 复核窗口、层级、长文本/表格滚动和可读性。由验收人实际操作受影响路径：改派/清空、冲突/刷新重试、键盘焦点/IME、搜索筛选和同 fixture 数据；用只读 DB 复核写后字段，归档实际运行前后原图、日志及负责人结论。
2. 逐一处置 `UI-WIN-001` / `004` 尚未定性的差异；产品问题进入独立 Issue，不在 #197 直接实现。额外 DPI/多屏、字号/高对比、其他外观/语言与完整辅助技术矩阵均 **NOT RUN**，不是本次判为 BLOCKED 的唯一或主因；不得当成通过。历史 #277 一次未受控的周首异常也未在本轮复现或排除。
3. [#173](https://github.com/wyz541/Kshift/issues/173) 已关闭，Windows 选择 **C（仅 Preview）**；[REL-011](../../specs/release.md#4-单一写入者和-promote)禁止把 Windows 加入 Stable 资产、签名或分发白名单。向 #173 交接本报告和 #196 原始证据；不重开或改写 #173 决策正文。未来若重新评估，要另建决策 Issue 并验证实际签名与安装/升级生命周期，即便 #197 将来通过也不自动批准。
