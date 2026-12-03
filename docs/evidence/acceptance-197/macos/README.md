---
slug: /evidence/acceptance-197/macos
title: "#197 合并后 macOS 终态验收证据"
type: evidence
status: review
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - macOS
  - acceptance
  - UI-WIN-001
  - UI-WIN-004
  - AX
description: 记录合并后 macOS 生产 App 的五视图、导航、筛选、搜索、编辑器和无写入边界；不替代人工 UX 签核。
---

# #197 合并后 macOS 终态验收证据

**结论：客观 macOS 证据已补，仍待人工 UX 签核。** 本记录不是 #197 PASS，也不改变 #194 的 Blocked 状态或 #173 的 Windows Preview-only 决定。软件输入的 AX/CGEvent/CUA 操作只能证明可执行路径、界面结构和截图事实，不能代替 UX 负责人对布局层级、可读性和跨平台允许差异作最终判断。

## 基线与环境

- 基线：`origin/main` = `e62cea5d835244470107259a7d93a09cb0c75168`。构建命令 `make mac-build`；Xcode 27.2（27B52），macOS 27.0.1（26A434），MacBook Pro M1 Max。
- 为避免碰到其他 agent 的旧 Kshift 进程，构建产物复制到独立 bundle `Kshift #197 Acceptance`，bundle id 为 `com.wyz541.kshift.issue197.macos.acceptance`，只使用该路径启动并通过 PID/window 定向采集。原构建 executable SHA-256 为 `6fd05f5d29c0a8b9b4104e6d16c124a2ac6b1542c1f1c2e3c9dfc1669df2d949`；唯一副本重新 ad-hoc 签名后的 executable SHA-256 为 `23905b11e26d63110ae7014733754f2e66f429a38eafc5e35c7b56354ec63cc9`。完整身份见 [environment.txt](environment.txt)。
- 窗口被设为 **1280×800 logical px**；Retina backing scale 2，原始窗口截图为 **2560×1600**。所有主图均来自该唯一 PID 的窗口，而非桌面合成截图；CUA 原始返回字节为 JPEG，因此保留为 `.jpg`。几何见 [window-geometry.json](window-geometry.json) 和 [screenshot-metadata.tsv](screenshot-metadata.tsv)。
- 夹具为仓库 `crates/kshift-client/examples/live_ui_fixture.rs` 的等价 Alpha/Beta 数据，不是共享 R25/R36 实例。独立 PostgreSQL 18.6 使用临时数据目录和独立端口；TLS 只读服务绑定随机 loopback 端口。Alpha Project 为 revision 5，项目时区 `Pacific/Kiritimati`，用户时区 `America/Los_Angeles`，固定时刻 `2026-11-14T10:30:00Z`，选中项目日 `2026-11-15`。摘要见 [fixture/summary.json](fixture/summary.json)，纯 JSON 数据库投影见 [fixture/readback.json](fixture/readback.json)，原始 psql transcript 见 [fixture/readback.transcript.txt](fixture/readback.transcript.txt)。
- 输入为 AX actions、文本属性和 CUA 点击，不是物理鼠标键盘；这足以证明产品路径可执行，但不是人工 UX 验收。

## 运行时结果

| 场景 | 实际观察 | 证据 |
| --- | --- | --- |
| 人员排期基线 | 显示 `November 15–21, 2026` 七天；Mia 和 Noah 两行；任务标题、状态、优先级和日期可见。 | [截图](screenshots/schedule.jpg) · [AX](ax/schedule.ax.txt) |
| 下一周 / 今天 | 下一周显示 `November 22–28, 2026`；点击今天回到 `November 15–21, 2026`，任务随之回到选中日。 | [下一周](screenshots/schedule-next.jpg) · [今天](screenshots/schedule-today.jpg) · [AX](ax/schedule-next.ax.txt) |
| Board | 三列：Mia 2 项、Noah 2 项、未分配 0 项；顶部汇总为当日 3、完成 1、受阻 1、完成率 33%。每列都暴露 `添加任务` 按钮，AX 标签包含对应负责人。卡片显示任务标题、状态和优先级语义色。 | [截图](screenshots/board.jpg) · [AX](ax/board.ax.txt) |
| 筛选 | Board 与 Table 选择“受阻”后都只留下 `Alpha review task`；筛选器 AX 明确报告 `已启用 1 个条件` 和 `1 项匹配`。 | [Board 筛选](screenshots/board-filter-open.jpg) · [Board 结果](screenshots/board-filter-blocked.jpg) · [Table 结果](screenshots/table-filter-blocked.jpg) |
| Calendar | 11 月 15 日显示 3 项任务；选中日详情位于月历下方。1280×800 首屏需要滚动一次才能完整看到详情；滚动后三条任务及状态均可见。 | [月历](screenshots/calendar.jpg) · [日详情](screenshots/calendar-day-details.jpg) · [AX](ax/calendar-day-details.ax.txt) |
| Table | 三行任务；选择列和六个有标题的列 `任务 / 状态 / 优先级 / 负责人 / 日期 / 版本` 可见；长负责人名在视觉单元格中使用省略号，但 AX 保留完整名称。搜索 `review` 后只剩 `Alpha review task`。 | [Table](screenshots/table.jpg) · [搜索](screenshots/table-search-review.jpg) · [AX](ax/table.ax.txt) |
| Editor | 从 Table 的 `Alpha review task` 打开右侧编辑器；包含标题、状态、优先级、负责人、开始日期、截止日期、说明、标签、取消与保存。开始日期底层值为 `nil`，AX 读作“未设置；选择器显示 November 15, 2026”；截止日期为 `November 15, 2026`。关闭编辑器，未保存。 | [编辑器](screenshots/editor.jpg) · [AX](ax/editor.ax.txt) |

精选的原始 AX 行按场景汇总在 [ax-facts.txt](ax-facts.txt)。服务端运行日志记录 TLS 启动和一次 GUI 刷新产生的 snapshot 请求：[server-runtime.log](logs/server-runtime.log)。

## UI-WIN-001 / 004 事实对照

对照源是 main 中 #196 的 Windows 证据：[Board](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-board.png)、[Calendar](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-calendar.png)、[Table](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-table.png)、[Editor](../../windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-editor.png)。原 Windows 证据使用 R25 clone，本记录使用当前仓库 fixture；因此只比较结构和呈现，不把任务条数或 revision 数值当成回归。

| 关注点 | 可证实的相同点 | 可核实的差异或边界 | 仍需人工判断 |
| --- | --- | --- | --- |
| 信息架构与导航 | 两端都提供人员排期、看板、日历、表格和任务编辑器；同一选中日、任务状态、优先级、负责人和日期的语义一致。 | macOS 同时显示左侧工作区侧栏和顶部视图切换；Windows 可见顶部切换。窗口 chrome 和菜单差异属于 `UI-WIN-004` 允许项。 | 导航层级和密度是否符合 `UI-WIN-001`。 |
| Board 汇总 / 每列新增 | 两端都以负责人为列并按状态显示卡片；Blocked 琥珀、Done 绿、P2 蓝并保留文字/符号。 | macOS 明确显示顶部 3/1/1/33% 汇总和每列“添加任务”；现有 Windows 原图只显示列计数和卡片，未显示这两组入口。 | Windows 是否需要同等汇总/每列新增入口，以及该差异是否超出 `UI-WIN-004`。 |
| Calendar 详情位置 | 两端都把所选自然日详情放在月历下方，任务行展示标题、优先级和状态。 | macOS 1280×800 首屏看不到日详情，需要一次滚动；Windows 150% 原图在同一窗口内可直接看到列表。 | 下方位置本身相同，但首屏可见性和滚动是否符合布局层级要求。 |
| Table 长字段可读性 | 两端六个具名列（任务/状态/优先级/负责人/日期/版本）顺序一致；长负责人/多负责人文本都会受到列宽限制。 | macOS 使用可见省略号且 AX 保留完整名称；Windows 归档图的最后一个多负责人员格在列边界处截断。 | 省略/截断是否仍满足可读性，还是需要 tooltip、换行或更宽列。 |
| Editor 字段与呈现 | 两端都从 Table 打开右侧编辑器；标题、状态、优先级、负责人、说明和保存/关闭操作存在。 | macOS 运行时显示独立开始/截止日期、标签与预览模式；现有 Windows 原图只显示一个计划日期且未显示标签。 | 字段组成差异是否属于允许差异；若否，应另行决策或修复。 |
| 状态色 | 两端在任务状态处可见 Blocked 琥珀/橙、Done 绿、P2 蓝，且不是仅靠颜色传递。 | 截图证明当前场景；未做逐像素或全部任务组合色彩矩阵。 | 色彩和文字组合在完整产品数据上的 UX 结论。 |
| 1280×800 | 五视图都从同一 1280×800 logical 窗口采集；Board、Table、Editor 和滚动后的 Calendar 内容可见。 | Calendar 日详情需滚动；Table 长字段省略；Editor 的开始日期为空值但视觉与 AX 的表述需要一起理解。 | “无裁切、层级正确、文字清晰”的最终人工结论。 |

按 `UI-WIN-004` 的字面范围，允许差异仅包括窗口 chrome、菜单、文件对话框、DPI 缩放和字体回退。因此上表中 Board 汇总/每列新增、Calendar 首屏可见性、Editor 字段组成和 Table 长字段呈现不能在本次证据里自行认定为允许差异。它们是需要 UX 决策的事实，不据此宣告产品回归。

## 无写入边界

所有操作均为导航、筛选、搜索和打开/关闭编辑器，没有点击保存，也没有修改任务。对独立数据库在操作前后执行 `pg_dump --data-only --inserts` 和显式 `BEGIN READ ONLY` JSON 查询；去掉 `pg_dump` 每次随机生成的 `\restrict/\unrestrict` 标记后，SQL dump 字节一致，提取出的纯 JSON 快照也字节一致。原始 psql transcript 保留为 `.transcript.txt`，纯 JSON 分别保留为 `.json`。见 [compare.txt](database/compare.txt)、[before.json](database/before.json)、[after.json](database/after.json) 和 [before transcript](database/before.transcript.txt)。

## 验证结果

- `make mac-build`：PASS（Xcode `BUILD SUCCEEDED`）。
- `swift test`：PASS；125 tests + 6 adapter tests，3 skipped，0 failures。
- `./scripts/check-r0.sh`：PASS；可选 Mermaid 解析未运行。
- `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 197`：0 errors / 0 warnings。
- `git diff --check e62cea5d835244470107259a7d93a09cb0c75168 <PR head>`：PASS；提交内容和规范化 SQL 均无 whitespace 错误。
- `make check-build-governance`：**FAIL（main 既有基线）**，三处 `xcodebuild` 命令缺少 `-derivedDataPath`：`docs/evidence/project-tabs/README.md:75`、`docs/evidence/source-reader/README.md:78`、`scripts/live-ui-mcp-scenario.sh:93`。本 PR 未改这些文件，不把它们记为通过。

## 未覆盖与门禁

- **人工 UX 终态验收：NOT RUN（仍为阻断项）。** 本记录由软件输入完成，不能由 UX 负责人签名，也不能替代合并后真实 UI 的布局、层级、可读性和跨平台差异判断。
- 未跑 VoiceOver、全键盘焦点顺序、IME、物理鼠标拖放、深浅色/大字号/高对比组合、其他语言和额外 DPI/多屏矩阵。
- 未执行任何保存、冲突或并发重试；本记录只证明所测路径读取一致且未写入。
- 未改变 #197 Project 状态、#194 关系、#173 的 Preview-only 决策，未声明 Windows Stable，也未关闭任何 Issue。

## 复现要点

1. 在独立 worktree 执行 `make mac-build`，记录 commit、App/executable SHA-256。
2. 复制 Debug App 到唯一 bundle 并改为唯一 bundle id；用精确 PID 和窗口定向 AX 操作，不复用其他 agent 的进程。
3. 启动独立临时 PostgreSQL 18 和隔离 TLS server，使用仓库 `live_ui_fixture` 的等价 Alpha/Beta 数据；不要连接共享 R25/R36。
4. 以 `KSHIFT_USER_TIME_ZONE=America/Los_Angeles`、`KSHIFT_NOW=2026-11-14T10:30:00Z`、`KSHIFT_INITIAL_VIEW_MODE=people_schedule` 启动唯一 App，设置窗口 AX size 为 1280×800。
5. 依次执行排期下一周/今天、Board 与 Table 的受阻筛选、Table 的 `review` 搜索、从 Table 打开编辑器；每次保存窗口截图和完整 AX 文本，并保持不保存。
6. 操作前后导出只读数据库快照并比较。人工 UX 负责人仍需使用同一已合并构建和同一夹具进行最终签核。
