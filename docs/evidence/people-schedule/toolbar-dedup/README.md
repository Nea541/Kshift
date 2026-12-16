---
slug: /evidence/people-schedule/toolbar-dedup
title: 人员排期工具栏职责去重证据
type: report
status: review
updated: "2026-12-14"
keywords:
  - 人员排期
  - toolbar
  - accessibility identifier
  - SwiftUI
  - Issue 383
description: 记录窗口 toolbar 与排期 toolbar 重复筛选入口的清理，以及 AX identifier 去重门禁。
---

# 人员排期工具栏职责去重证据

## 触发原因

视觉复核显示窗口 toolbar 与人员排期内容 toolbar 同时存在筛选按钮，而且两者都使用 `filter-button` accessibility identifier。该重复既浪费横向空间，也让 AX 查询和自动化难以区分职责归属。

本轮只调整 toolbar 控件职责与审计门禁，不改变筛选、搜索、排序、刷新或新建任务行为。

## 设计结果

- 窗口 toolbar 独占 search / filter / refresh / new。
- 人员排期 toolbar 保留 presentation、上一周期 / 今天 / 下一周期、日期、任务人数、period、density、sort、settings。
- 删除人员排期 toolbar 内的重复 filter。
- `UI-PPL-040` 明确窗口 toolbar 与排期 toolbar 的单一职责边界。
- AX audit 增加 duplicate app-owned identifier 检测；AppKit 私有 selector（例如 `_processRequest:`）不参与该检查。

## 截图

| 场景 | 文件 | 实际窗口 |
| --- | --- | --- |
| 用户反馈 Before crop | [before-toolbar-crop.png](before-toolbar-crop.png) | 用户提供的局部截图，1504×189 |
| Light 1180×800 | [after-toolbar-light-1180x800.png](after-toolbar-light-1180x800.png) | 1180×800 |
| Light 1440 宽 | [after-toolbar-light-1440x845.png](after-toolbar-light-1440x845.png) | AX 请求 1440×1000，当前屏幕 work area clamp 为 1440×845 |
| Dark 1180×800 | [after-toolbar-dark-1180x800.png](after-toolbar-dark-1180x800.png) | 1180×800 |
| Dark 1440 宽 | [after-toolbar-dark-1440x845.png](after-toolbar-dark-1440x845.png) | AX 请求 1440×1000，当前屏幕 work area clamp 为 1440×845 |

## 实际结果

- 窗口 toolbar 只有一个 `filter-button`。
- 排期 toolbar 不再包含 filter；右侧只保留 sort 与 schedule settings。
- AX tree：319 elements、48 interactive elements、0 issues、0 duplicate application identifiers。
- 原有 search/filter/refresh/new、周期导航、密度、排序和设置仍可访问。
- 结构化结果见 [interaction-results.json](interaction-results.json)，截图尺寸与 SHA-256 见 [screenshot-metrics.json](screenshot-metrics.json)。

## 实际命令与结果

```text
swift build --target KshiftUI
PASS

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter PeopleScheduleTests
PASS — 20 tests, 0 failures

xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug -derivedDataPath "$PWD/build/DerivedData" build
PASS — BUILD SUCCEEDED

swift scripts/audit-macos-accessibility.swift <pid> accessibility-audit.json
PASS — 0 issues; duplicate identifiers empty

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

- 当前显示工作区无法保持 1440×1000 高度，真实证据为 1440×845；1180×800 为精确尺寸。
- 本轮没有把排序与设置合并成单一自定义玻璃容器；保留两个原生工具按钮，避免叠层玻璃和自绘材质。
