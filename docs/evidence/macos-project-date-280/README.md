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

目前 `ProjectNaturalDateTests` 已覆盖项目日和两个其他时区的跨日差异、打开编辑器/选中日期不发命令、只改标题时保留 nil、以及显式改开始/截止后按项目日期编码保存请求。真实语音和联机保存仍不由这些测试替代；无保存的实际日期调整见第二次实测。重验语音时先人工校准 VoiceOver cursor 与固定构建的 `task-due-date`，核对目标 PID；有多个同名 Kshift 时不要以 Application Chooser 的通用名称作为 PID 证据。
