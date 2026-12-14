---
slug: /evidence/people-schedule/timeline-bar-refinement
title: 人员排期时间轴任务条视觉收敛证据
type: report
status: review
updated: "2026-12-14"
keywords:
  - 人员排期
  - 时间轴
  - 任务条
  - Liquid Glass
  - SwiftUI
  - Issue 383
description: 记录 PeopleSchedule regular 时间轴任务条从高饱和胶囊收敛为日对齐圆角条的设计和真实 macOS App 证据。
---

# 人员排期时间轴任务条视觉收敛证据

## 触发原因

用户视觉复核指出时间轴任务条仍像高饱和的大胶囊：多日任务跨度边界不清、起止范围不可见、空白的横向条占据过多注意力，且 priority 色与 blocked/done 状态色互相争夺语义。

本轮只迭代 regular macOS 时间轴。compact 任务条、负荷矩阵、筛选、排序、拖拽、Quick Edit 和状态写入语义保持不变。

## 设计结果

- Regular 任务条由 full capsule 改为 `RoundedRectangle(cornerRadius: 10, style: .continuous)`，按自然日列对齐。
- Light / Dark tint opacity 降至 `0.14` / `0.24`，整条任务条不再使用高饱和大色块。
- 状态徽章由 26pt 缩小为 22pt，保留明确状态语义和 44pt 状态菜单 hit target。
- Priority 由独立的小 badge 表达，P0 不再和被阻塞状态共用同一整条红色块。
- 多日任务显示内部日分隔；当任务条宽度至少 220pt 时显示 `N 天`，并为标签预留 trailing 空间。
- Hover 时显示左右 resize boundaries；透明 resize gesture 的 44pt/12pt 交互区域保持不变。
- 更新 `UI-PPL-006`、`UI-PPL-017`，新增 `UI-PPL-042`。

## 截图

| 场景 | 文件 | 实际窗口 |
| --- | --- | --- |
| 用户反馈的 Before crop | [before-timeline-crop.png](before-timeline-crop.png) | 用户提供的局部截图 |
| Light 1440 宽 | [timeline-light-1440x845.png](timeline-light-1440x845.png) | AX 请求 1440×1000，当前屏幕工作区 clamp 为 1440×845 |
| Dark 1440 宽 | [timeline-dark-1440x845.png](timeline-dark-1440x845.png) | AX 请求 1440×1000，当前屏幕工作区 clamp 为 1440×845 |
| Light 1180×800 | [timeline-light-1180x800.png](timeline-light-1180x800.png) | 1180×800 |
| Dark 1180×800 | [timeline-dark-1180x800.png](timeline-dark-1180x800.png) | 1180×800 |
| Quick Edit | [quick-edit-dark-1180x800.png](quick-edit-dark-1180x800.png) | 1180×800；点击多日任务条后打开对应任务 Popover |

1440×1000 请求由 `capture-macos-window.swift` 通过 AX `AXSize` 设置，但当前显示工作区将高度 clamp 到 845pt。证据保留了原始请求值和实际 AX 尺寸，没有把它写成 1440×1000。

## 实际交互结果

- Demo 模式打开 Launch Room 后，人员排期展示 `6 项任务 · 3 人`。
- `Schedule launch window` 在 AX 中报告 `2026-12-14 至 2026-12-17`；视觉任务条显示 `4 天`、内部日分隔和独立 P0 badge。
- 点击 `Schedule launch window` 打开 Quick Edit Popover，标题、进行中状态、紧急优先级、Mia Chen、开始日期、截止日期、Markdown 和标签均正确。
- 关闭 Popover 后回到同一排期状态。
- 外部 AX 审计：313 个元素、49 个交互元素、0 个问题；系统 scroll/stepper/window chrome 按现有审计规则豁免。
- screenshot 结构、OCR、尺寸和 SHA-256 记录在 [screenshot-metrics.json](screenshot-metrics.json)。

## 实际命令与结果

```text
swift build --target KshiftUI
PASS

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter PeopleScheduleTests
PASS — 20 tests, 0 failures

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test
PASS — all XCTest/Swift Testing suites, 0 failures

make mac-build
PASS — BUILD SUCCEEDED

swift scripts/audit-macos-accessibility.swift <pid> accessibility-audit.json
PASS — 0 issues

./scripts/check-r0.sh
PASS

./scripts/check-platform-boundaries.sh
PASS

python3 scripts/check_reverse_coverage.py
PASS

bash scripts/test-cli-contract.sh
PASS
```

## 未覆盖

- 当前显示工作区无法保持 1440×1000 高度，因此真实证据为 1440×845；1180×800 为精确尺寸。
- Hover resize-boundary 已实现，但当前 CUA primitive 没有独立 pointer-hover 截图；透明左右 resize gesture 和既有长度调整测试继续覆盖行为。
- Quick Edit 内部存在既有 tag/editor AX 小目标；本报告只对排期表面声明 0 issues，不把编辑器表面混入该结论。
- 直接指针拖拽改派未重复录像；现有 move/reassign 回归继续覆盖数据和 revision 不变量。
