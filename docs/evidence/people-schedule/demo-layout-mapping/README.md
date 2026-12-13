---
slug: /evidence/people-schedule/demo-layout-mapping
title: 人员排期 Demo 布局映射 macOS App 证据
type: report
status: review
updated: "2026-12-13"
keywords:
  - 人员排期
  - 负荷矩阵
  - SwiftUI
  - Issue 383
  - 视觉验收
description: 记录将人员排期 Demo 的信息层级和双视图结构映射到 macOS SwiftUI App 的实现、实际截图和交互验证。
---

# 人员排期 Demo 布局映射 macOS App 证据

## 触发原因

Issue #383：人员排期页使用 Demo 的信息层级与布局结构迭代，但保留 App 已有的任务条、Quick Edit、拖拽改期、人员改派、筛选、排序、键盘和 VoiceOver 能力。Demo 只作为结构参考，正式界面仍使用原生 SwiftUI 控件和 macOS 视觉语言。

## Before / After

- Before：[macOS 人员排期基线](../macos-people-schedule-final.png)。该图来自本 Issue 之前的兼容实现，保留了重复的项目/日期大标题和两段内容工具区。
- After：[明色时间轴](macos-timeline-light.png)、[明色负荷矩阵](macos-matrix-light.png)。

本轮在 regular macOS 人员排期中移除了额外的项目大标题与重复说明行，只保留一条内容工具区：展示形态、周期导航、日期、任务/人员摘要、周/月、密度、排序、筛选和布局设置。负荷矩阵与时间轴共享同一任务事实、筛选和周期状态。

## 截图

所有截图为同一 Debug App 的 2560 × 1600 Retina 屏幕采集，使用 `KSHIFT_DEMO_MODE=1`、`KSHIFT_INITIAL_VIEW_MODE=people_schedule`。颜色模式和大字号通过 `KSHIFT_FORCE_COLOR_SCHEME`、`KSHIFT_FORCE_DYNAMIC_TYPE` 固定。

| 场景 | 文件 | 结果 |
| --- | --- | --- |
| 时间轴 Light | [macos-timeline-light.png](macos-timeline-light.png) | 单一内容工具区、人员列、跨日任务条 |
| 时间轴 Dark | [macos-timeline-dark.png](macos-timeline-dark.png) | 暗色层级、任务状态和选中日期可辨认 |
| 负荷矩阵 Light | [macos-matrix-light.png](macos-matrix-light.png) | 人员 × 自然日、每条任务独立可编辑 |
| 负荷矩阵 Dark | [macos-matrix-dark.png](macos-matrix-dark.png) | 暗色单元格边界、今日列和任务优先级可辨认 |
| Quick Edit | [macos-matrix-quick-edit.png](macos-matrix-quick-edit.png) | 点击 `Ship brief` 打开对应任务的 Popover，而不是只打开单元格首项 |
| 空白格创建 | [macos-matrix-blank-cell-create.png](macos-matrix-blank-cell-create.png) | Noah Li / Dec 14 被预填到新建任务表单 |
| 筛选与排序 | [macos-timeline-filter-sort.png](macos-timeline-filter-sort.png) | P0 筛选后为 1 项匹配；优先级排序已选中 |
| Accessibility 大字号时间轴 | [macos-timeline-accessibility3.png](macos-timeline-accessibility3.png) | 文本放大后可通过水平滚动访问日期和任务，无控件重叠 |
| Accessibility 大字号矩阵 | [macos-matrix-accessibility3.png](macos-matrix-accessibility3.png) | 人员列和日期列放大后保持独立滚动与可编辑任务 |

## 实际交互结果

- `负荷矩阵 / 时间轴` 分段切换成功，切换不修改 revision。
- `下一周期` 将范围从 `Dec 13–19` 推至 `Dec 20–26`；`今天` 恢复为 `Dec 13–19`。
- P0 筛选将 `6 项任务` 缩为 `1 项任务`；重置后恢复 6 项，排序恢复手动顺序。
- 点击矩阵中的 `Ship brief` 打开标题为 `Ship brief` 的编辑 Popover，证明任务级点击目标正确。
- 点击 Noah Li / Dec 14 空白格打开新建任务 Popover，负责人、开始日期和截止日期分别为 `Noah Li`、`December 14, 2026`、`December 14, 2026`。
- 外部 AX 审计：383 个元素、62 个交互元素、0 个问题、缺少标识符 0。
- 直接鼠标拖拽改派本轮未重复执行；对应状态和日期不变量由 `testMoveScheduleTaskUpdatesAssigneeAndPreservesDuration` 覆盖。未运行项不写作手工通过。

结构化结果见 [interaction-results.json](interaction-results.json)。

## 实际命令与结果

```text
swift build --target KshiftUI
PASS

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter PeopleScheduleTests
PASS — 19 tests, 0 failures

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test
PASS

xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug -destination 'platform=macOS' -derivedDataPath "$PWD/build/DerivedData" build
PASS — BUILD SUCCEEDED

swift scripts/audit-macos-accessibility.swift <pid> accessibility-audit.json
PASS — 0 issues

./scripts/check-r0.sh
python3 scripts/check_capability_catalog.py
./scripts/check-platform-boundaries.sh
python3 scripts/check_reverse_coverage.py
PASS
```

环境：Apple M1 Max、64 GB、macOS 27.0.1 (26A434)、arm64、Debug App。

## 未覆盖

- 直接鼠标拖拽改派的实机录制：未运行。
- iOS / iPhone 人员排期：本 Issue 未改版。
- 真实用户视觉终验：等待 Issue owner 验收。
