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

目前 `ProjectNaturalDateTests` 已覆盖项目日和两个其他时区的跨日差异、打开编辑器/选中日期不发命令、只改标题时保留 nil、以及显式改开始/截止后按项目日期编码保存请求。真实语音、全窗 After、焦点交互和真实 DB 回读不由这些测试替代。
