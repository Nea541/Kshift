---
slug: /evidence/macos-project-date-280
title: macOS 项目日期无障碍回归证据
type: report
status: review
updated: "2026-12-03"
keywords:
  - macOS
  - VoiceOver
  - DatePicker
  - natural date
description: 记录 #280 原生 AX 回归与 VoiceOver 验收边界。
---

# macOS 项目日期无障碍回归证据

## Before：#278 提供的现场证据

- [原生 VoiceOver 字幕](https://github.com/wyz541/Kshift/blob/6465c46467fbda573919b527109cdbe515552e7c/docs/evidence/windows-views/2026-12-03-macos-editor-date-ax/voiceover-due-date.png)、[编辑器原窗](https://github.com/wyz541/Kshift/blob/6465c46467fbda573919b527109cdbe515552e7c/docs/evidence/windows-views/2026-12-03-macos-editor-date-ax/voiceover-editor-window.png)、[原生 AX](https://github.com/wyz541/Kshift/blob/6465c46467fbda573919b527109cdbe515552e7c/docs/evidence/windows-views/2026-12-03-macos-editor-date-ax/voiceover-editor-r25.ax.json) 和[只读 DB 对照](https://github.com/wyz541/Kshift/blob/6465c46467fbda573919b527109cdbe515552e7c/docs/evidence/windows-views/2026-12-03-macos-editor-date-ax/README.md)。
- 原生值为 `CFDate 2026-11-14T10:00:00Z`；VoiceOver 读 `November 14 2026`，可见值和 `due_on` 均为 `2026-11-15`。

## After：自动原生 AX（2026-12-03，Asia/Shanghai）

在 macOS 27.0.1 / Xcode 27.2 上，用独立、透明、不激活的 AppKit 窗口托管本分支实际 `PlannerView`（Table 模式）和 `TaskEditorView`（popover 布局），使用内存 `FakeKshiftClient` 和 `en_US` 显示语言。用 `AXUIElementCopyAttributeValue` 从另一个进程读取。未操作前台、未使用真实存储、未启动 VoiceOver；这些 JSON 不是实际语音、键盘焦点移动或视觉证据。

| 项目时区 | macOS 时区 | 应用用户时区 | 选中/截止日期；开始日期 | 原生 AX（exit 0） |
| --- | --- | --- | --- | --- |
| `Pacific/Kiritimati` | `Asia/Shanghai` | `UTC` (`GMT`) | 11 月 15 日；nil | [AX 原始结果](ax-kiritimati-start-unset.json) |
| `Pacific/Kiritimati` | `Asia/Shanghai` | `UTC` (`GMT`) | 11 月 15 日；11 月 14 日 | [AX 原始结果](ax-kiritimati-start-set.json) |
| `UTC` (`GMT`) | `Asia/Shanghai` | `UTC` (`GMT`) | 11 月 15 日；nil | [AX 原始结果](ax-utc-project.json) |

三个控件均为 `AXDateTimeArea`，有标签、`AXFocused` 属性和 `AXIncrement` / `AXDecrement` 动作；`AXValue` 已是地区格式化文本，而非 `CFDate`。未设置开始日期同时说出未设置和可调的预填日期。每次读完三个控件，独立夹具记录 **0** 条写入请求。

## After：真实 TLS/PG 夹具（2026-12-03，Asia/Shanghai）

使用固定构建 `6f2736139b73843a823e54843fdc1484b91aa9af`（macOS 27.0.1 / Xcode 27.2，实机 `en_CN` / Gregorian / Dark）。新进程 PID `71014` 连接 #278 同一 TLS/PG 夹具；旧 R25/v1 进程 PID `16452` 保留。夹具在复测时已到 **Alpha Project R36 / 目标任务 v3**，不是 R30；仍为同一 `Alpha review task`（`5cc3823f-f6d9-4154-aa08-412f254d3ed3`）。没有回滚或改写夹具。项目 `Pacific/Kiritimati`、系统 `Asia/Shanghai`、应用用户 `UTC`；`KSHIFT_NOW=2026-11-15T12:00:00Z` 对项目已经是 11 月 16 日，用“前一天”选中 11 月 15 日。

| 证据 | 实测 |
| --- | --- |
| [主窗口与完整锚定编辑器](after-main-and-editor.png) | `screencapture -x -o -l6170`，原始 2932×1600；Table、主选择器和截止日期均为 11 月 15 日。 |
| [完整编辑器源码模式](after-editor-source.png) | `screencapture -x -o -a -l6208`，原始 1172×1212；标题、日期、源码、取消和保存按钮均可见。 |
| [同一焦点的原生 AX 摘录](live-focused-ax.json) / [回归脚本原始输出](live-date-probe.json) | 2026-12-02 22:12:58 UTC，目标 PID 前台，`task-due-date` 的 `AXFocused=true`、`AXValue="November 15, 2026"`；开始／截止／主控件均保留增减动作。 |
| PostgreSQL [实测前](live-db-before.json) / [实测后](live-db-after.json) | [只读事务](readback.sql)；除取证时间外 JSON 完全一致：`planned_on=2026-11-15`、`starts_on=null`、`due_on=2026-11-15`，三列都为 `date`；没有保存或修改任务。 |
| 真实 VoiceOver 字幕 | **未证实目标焦点的口播。** 已用原生字幕面板实际尝试 VO–F3 / VO–F4。目标进程和编辑器的 AX 显示正确焦点，但字幕指向先前应用或旧同名 Kshift 的搜索字段；未将不匹配的字幕当成产品结果，也未停止旧实例或更改系统设置。 |

捕获的程序 SHA-256：`57baf4c86c38b38d47b64410f7212cd0d8712ed5ac93a7461cbc2fc9a3646b6b`；Debug dylib：`f879766851bf8e00ddc12ca753ce8fcda9486f72e76b94a589fa10014fd63f81`。结束后仅退出本次验证进程并恢复原前台。原始截图未裁切、缩放或合成。[归档校验](SHA256SUMS)。

注意：点击日期文字还会打开系统原生日历，出现独立、无产品标识的日历 AX 节点，仍可返回 `CFDate`；未验证该日历内部的 VoiceOver 导航，不把它等同于三个具名控件的 AX 结果。

## 再次实测：排除同名标识与验证键盘日段

2026-12-03（Asia/Shanghai）第二次前台验证：在本工作区 `build/DerivedData` 内临时复制同一 Debug 构建，只改探针副本的应用身份（`K280DateVoiceProbe` / `com.wyz541.kshift.mac.voice-test-280`）及可执行文件名，未改产品目标或程序内容。可执行文件和 Debug dylib 的 SHA-256 均与上表的标准构建一致。前台探针 PID `95903`，同一 Alpha Project R36/v3、同一 TLS/PG 和三时区，旧 R25 PID `16452` 保留。

- **键盘通过**：聚焦截止日期并移动到日段，按 `Up` 由 11 月 15 日到 16 日，按 `Down` 回到 15 日；三个 [原生 AX 检查点](voiceover-cursor-retest/day-keyboard-checkpoints.json) 均显示截止日期仍有焦点，开始日期仍未设置。没有点击保存。[只读 DB 前](voiceover-cursor-retest/db-before.json)与[只读 DB 后](voiceover-cursor-retest/db-after.json)除取证时间外完全一致。
- **VoiceOver 游标仍未与目标同步**：切换到唯一身份后，原生快照确认前台 PID `95903`，截止字段 `AXFocused=true`、`AXValue=November 15, 2026`（[同一时段 AX](voiceover-cursor-retest/after-vo-focus.json)、[完整原窗](voiceover-cursor-retest/full-window.png)、[脚本输出](voiceover-cursor-retest/native-date-probe.json)）。但 VO–Shift–F4 同步尝试后，原生 [VO–F3 字幕](voiceover-cursor-retest/vo-f3-unmatched.png)和 [VO–F4 字幕](voiceover-cursor-retest/vo-f4-unmatched.png)仍报非目标 `Git section`；[应用选择器查询的字幕](voiceover-cursor-retest/chooser-unmatched.png)也未返回探针。它们是未对准目标的诊断记录，不是修复后的日期口播，也没有证明日期仍被读早一天。仅更换 bundle identity 没有解决当前取证环境的游标问题；需要人工在实际 VoiceOver 会话中把游标定位到截止控件复测。

未改系统 VoiceOver 设置。只退出探针进程，恢复原前台，未关闭其他实例，未改动数据库。

## 最终实机 After：VoiceOver 读出 11 月 15 日

2026-12-03（Asia/Shanghai），通过“系统设置 → 辅助功能 → VoiceOver”完成 **开启 → 关闭 → 开启**；恢复原开启状态，未改变其他偏好。原生 VoiceOver PID 从 `70246` 变为 `17845`（[运行记录](voiceover-after/runtime.txt)）。重新聚焦后，早期仅替换 AX 值的构建实际只能朗读「截止日期，date area」，没有日期：[原生字幕](voiceover-after/value-only-vo-f3.png) / [匹配的 AX](voiceover-after/value-only-ax.json)。因此最终实现把同一个项目日期文本也附加到原生控件的 AX 标签，而不是把字符串 `AXValue` 当成 VoiceOver 成功证据。

最终代码构建 `21b7ee522c65da95fc6f15ab0551beed85c6ca93`。使用标准产物的测试副本 `K280DateVoiceFinal`（独立身份 `com.wyz541.kshift.mac.voice-final-280`，PID `21058`）；只有副本的名称和 bundle 元数据不同，原始文件内容不变。标准构建和副本的可执行文件 SHA-256 都为 `57baf4c86c38b38d47b64410f7212cd0d8712ed5ac93a7461cbc2fc9a3646b6b`，Debug dylib 都为 `3659d99866cc6dcdfdbc6cf675a7bae55690a6e279358ed63ca3083d36a971a1`。同一个 Alpha Project R36/v3 TLS/PG 夹具、同一任务，设备 `Asia/Shanghai`、项目 `Pacific/Kiritimati`、应用用户 `UTC`。

| 覆盖面 | 真实观察 |
| --- | --- |
| 截止日期 | [VO–F3](voiceover-after/due-vo-f3.png) 与 [VO–F4](voiceover-after/due-vo-f4.png) 的原始字幕均出现「截止日期, November 15, 2026」。 |
| 开始日期 | [VO–F3](voiceover-after/start-unset-vo-f3.png) 报「开始日期, 未设置；选择器显示 November 15, 2026」，没有把预填值说成已保存。 |
| 主日期选择器 | [VO–F3](voiceover-after/planner-vo-f3.png) 报「选择日期, November 15, 2026」。 |
| 原生 AX 与完整窗口 | [三处 AX 检查点](voiceover-after/native-focused-checkpoints.json)、[原生脚本原始结果](voiceover-after/native-date-probe.json)，和[无裁主窗与编辑器](voiceover-after/full-window.png)（2932×1600）、[原始源码编辑器窗口](voiceover-after/editor-source.png)（1172×1212）。主选择器、编辑器和 Table 均显示同一个项目日。 |
| 键盘日期调节与只读数据库 | 截止日段 `Up` / `Down` 从 15 日到 16 日再回到 15 日；[焦点与日期](voiceover-after/day-keyboard-checkpoints.json)持续正确，[原生字幕](voiceover-after/day-increment-vo-f3.png)也报 `November 16, 2026`。未保存；[只读 DB 前](voiceover-after/db-before.json)与[只读 DB 后](voiceover-after/db-after.json)除采集时间外完全一致，`starts_on=null`。 |

普通时区对照：同一最终代码的独立原生窗口（项目与用户均为 `UTC`，设备 `Asia/Shanghai`）通过[三控件 AX 标签/值检查](voiceover-after/utc-project-ax.json)，记录 0 条写请求；未在该对照窗口运行 VoiceOver。

字幕直接捕获 VoiceOver 拥有的窗口 `6339`，未用 AX 文本生成、裁剪或拼接。每次原生聚焦后用 VO–Shift–F4 将 VoiceOver 游标移至键盘焦点，再用 VO–F3 / VO–F4 朗读。完成后仅退出探针、恢复原前台，旧 R25 实例保留。真实保存/服务回读不属于本次只读实测。

## 独立评审补测：泰历环境与写入回读

针对评审指出的 `th_TH` + Buddhist 日历反例，最终代码 `c28d6ebc441f4d204702f6a2389c805806e6ebe4` 让三个具名 macOS DatePicker 使用与项目日期 AX 格式化相同的 Gregorian calendar，同时保留地区格式和项目时区；iOS 保留原先系统日历设置。`ProjectNaturalDateTests.testNativeDatePickersUseProjectCalendarInThaiBuddhistEnvironment` 用实际 `PlannerView` / `TaskEditorView` 的三个 AppKit `NSDatePicker` 验证年份 2026 和 11 月 14/15 日；移除日历覆盖的[反事实测试](calendar-and-roundtrip/thai-buddhist-negative.txt)在三个控件均观察到 Buddhist 2569，恢复覆盖后通过。该 AppKit 对照不运行 VoiceOver；生产 App 的后续真实 VoiceOver 见下节。

另用**独立、可丢弃 Docker PostgreSQL 18 + loopback TLS** fixture（`live_ui_fixture` seed，非 R25/R36 共享夹具）运行真实保存。透明无激活 AppKit host 内托管生产 `TaskEditorView`；在 `th_TH` / Buddhist 环境，用真实 `NSDatePicker` 的目标/动作更新绑定，用原生 `AXPress` 触发产品的 Save，然后从新原生进程以真实 Swift `RustClient` 经 FFI/TLS 重新打开同一任务。通过同一 [BEGIN READ ONLY 查询](calendar-and-roundtrip/readback.sql)核对三个 PostgreSQL `date` 列、任务版本、项目 revision 与 `update_task` 审计数量。未操作旧 fixture 或使用 SQL 直接写任务。

| 检查点 | PostgreSQL | 结果 |
| --- | --- | --- |
| Seed R5/v1 | [原始读回](calendar-and-roundtrip/roundtrip-before.json) | `planned_on=11-15`、`starts_on=null`、`due_on=11-15`，0 次更新 |
| 编辑截止，留空开始；保存 R6/v2 | [保存前 AX](calendar-and-roundtrip/roundtrip-phase1-before-save.ax.json) / [PG](calendar-and-roundtrip/roundtrip-nil-start.json) | `planned_on=11-16`、`starts_on=null`、`due_on=11-16`，1 次更新 |
| 编辑开始、截止；保存 R7/v3 | [保存前 AX](calendar-and-roundtrip/roundtrip-phase2-before-save.ax.json) / [PG](calendar-and-roundtrip/roundtrip-dates-saved.json) | `planned_on=11-14`、`starts_on=11-14`、`due_on=11-17`，2 次更新（沿用既有 planned-on 选择语义） |
| 新进程重新打开 R7/v3 | [AX](calendar-and-roundtrip/roundtrip-after-reopen.ax.json) / [PG](calendar-and-roundtrip/roundtrip-after-reopen.db.json) / [重开输出](calendar-and-roundtrip/editor-reopen.txt) | 日期均为 2026，开始 14 日、截止 17 日；无额外更新 |

[测试 host 源码](calendar-and-roundtrip/NativeRoundtrip.swift)（`K280_PHASE=1/2/0` 分别编辑仅截止、编辑两字段、只读重开，`K280_TASK_ID` 为新 seed 返回的任务 ID；使用现有 TLS fixture 环境）。复测完成后停止独立服务并销毁独立容器/数据库，凭据未归档。

## 最终生产 App：Buddhist 启动环境、键盘保存与真实 VoiceOver

2026-12-03（Asia/Shanghai）另起一套独立 Docker PostgreSQL 18 + loopback TLS 夹具。使用生产 macOS App 的隔离副本 `K280DateThaiGUI`，应用代码 `c28d6ebc441f4d204702f6a2389c805806e6ebe4`；副本仅改身份及可执行文件名，标准和副本二进制 SHA-256 相同：主程序 `57baf4c86c38b38d47b64410f7212cd0d8712ed5ac93a7461cbc2fc9a3646b6b`，Debug dylib `00cf403d65995dc007f60f81377b76c0c0664245bafaabe120d3a4c96b9091a7`。每次 App 启动注入 `-AppleLocale th_TH@calendar=buddhist`（[同启动参数的 Foundation 对照](thai-full-app/runtime.txt)显示 Buddhist），没有更改主机系统日历/语言；原生字幕在本机语音配置下仍用英语读月份。项目 `Pacific/Kiritimati`、设备 `Asia/Shanghai`、应用用户 `UTC`。`KSHIFT_NOW=2026-11-15T12:00:00Z` 对项目是 16 日，点击“前一天”选中 15 日。

| 步骤 | 观察 |
| --- | --- |
| [R5/v1 基线](thai-full-app/pg-before.json) | 截止和计划为 `2026-11-15`，开始为 `null`。 |
| 只键盘修改标题并保存 | [保存前 AX](thai-full-app/title-only-before-save.ax.json) 和 [R6/v2 读回](thai-full-app/pg-title-only.json)：标题改变，开始仍 `null`，截止和计划仍为 `2026-11-15`。 |
| 键盘显式修改起止日期，并保存两个版本 | 用原生日期日段先将两个字段设为 16 日并保存 [R7/v3](thai-full-app/pg-explicit-16.json)，再将两个字段设为 15 日并保存 [R8/v4](thai-full-app/pg-explicit-15.json)。两次保存前的原生 AX：[16 日](thai-full-app/staged-16.ax.json)、[15 日](thai-full-app/staged-15.ax.json)。 |
| 退出并重新启动，打开同一任务 | [完整窗口](thai-full-app/reopen-full-window.png) / [独立编辑器](thai-full-app/reopen-editor-only.png) / [独立 Table](thai-full-app/reopen-table-only.png)；Table 为 `2026-11-15` / `v4`，编辑器显示 `15/11/2026`，三个原生 [AX 标签和值](thai-full-app/reopen-probe.ax.json)均包含 `15 November 2026`。[只读 PG](thai-full-app/pg-after-reopen.json)与保存后完全相同（三列均为 `date`、三次 `update_task`）。 |
| 真实 VoiceOver | [截止 VO–F3](thai-full-app/reopen-due-vo-f3.png)和 [VO–F4](thai-full-app/reopen-due-vo-f4.png)均读 `15 November 2026`；[开始](thai-full-app/reopen-start-vo.png)和[主选择器](thai-full-app/reopen-planner-vo.png)同样读出该日期。[同一时段焦点、窗口和 Table AX](thai-full-app/reopen-focused-checkpoints.ax.json)。 |

保存操作均由真实 App 界面发出；核对 SQL 为 [BEGIN READ ONLY 查询](calendar-and-roundtrip/readback.sql)。截图为未裁剪、未缩放的原生窗口捕获；字幕取自 VoiceOver 窗口 `6339`，不是 AX 文本。测试后仅退出新的 App/服务，销毁独立测试数据库和凭据，恢复原前台；共享 R25/R36 夹具及旧 App 未修改。

## 如何在 Kshift Dev 重跑

用有 Accessibility 权限的终端，对已经启动、打开目标项目的 macOS Debug App 执行。先在 Table 中选中 2026-11-15，按当前地区格式填写期望值：

```sh
swift scripts/test-macos-project-date-ax.swift "$PID" 'planner-date-picker=November 15, 2026'
```

打开开始日期未设置的目标任务的锚定编辑器后：

```sh
swift scripts/test-macos-project-date-ax.swift "$PID" \
  'task-start-date=未设置；选择器显示 November 15, 2026' \
  'task-due-date=November 15, 2026'
```

脚本只读原生 AX，不改变焦点或提交日期；不匹配会输出诊断并返回非零。在 VoiceOver 原生字幕面板，用与 #278 相同的焦点执行 VO–F3 / VO–F4，截取字幕和完整编辑器窗口，另记录复测 build、fixture revision 与只读 DB 值。真正调整日期并保存只用可丢弃夹具。

目前 `ProjectNaturalDateTests` 已覆盖项目日和两个其他时区的跨日差异、打开编辑器/选中日期不发命令、只改标题时保留 nil、以及显式改开始/截止后按项目日期编码保存请求。实际 VoiceOver 见最终实机 After；独立可丢弃夹具的保存回读见评审补测。重验语音时先人工校准 VoiceOver cursor 与固定构建的 `task-due-date`，核对目标 PID；有多个同名 Kshift 时不要以 Application Chooser 的通用名称作为 PID 证据。
