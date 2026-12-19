---
slug: /evidence/issue-508-apple-calendar-day-view
title: Issue #508 — Apple Calendar 式日视图修复
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Apple Calendar
  - Day View
  - Time Grid
  - Mini Month
  - Accessibility
description: 记录人员排期日视图与共享日历日视图收敛为 Apple 日历式时辰表、右侧详情预览和迷你月历的代码、截图、AX 与测试证据。
---

# Issue #508 — Apple Calendar 式日视图修复

## 结论

PASS（真实 macOS App、AX、Swift tests、macOS/iOS Debug build 与 R0 均通过，等待 PR 合并）。原人员排期 `.day` 按负责人分组的竖向列表已替换为 Apple Calendar 式午时表 + 右侧详情辅助栏；共享日历 `.day` 同步获得同一辅助栏与迷你月历。

## 根因与修复

- 根因：`PeopleScheduleCalendarContentView` 的 `.day` 与 `.week/.multiDay` 共用 `PeopleScheduleDayColumnsView`，因此日视图渲染成按负责人分组的卡片；共享日历 `.day` 复用时间轴但没有详情 / 月历辅助栏。
- 新增 `Sources/KshiftUI/CalendarDayInspector.swift`：
  - `PlannerCalendarDayWorkspace`：左侧共享 `PlannerCalendarTimelineView`（单日时辰表、全天带、当前时间线），右侧 280–320pt `PlannerCalendarDayInspector`；窄宽度改为详情 Sheet。
  - `PlannerCalendarDayInspector`：六周迷你月历、今天 / 选中日高亮、日期切换、事项详情预览、状态 / 优先级 / 负责人 / 日期 / 时间 / 时长 / 标签 / Markdown 描述。
  - 未选择时显示「未选择事项」与当前日摘要；选中后提供「打开详情」与「编辑任务 / 编辑时间块」入口。
- `PlannerCalendarTimelineView` 新增 `opensDetailsOnTap` 与 `onSelectTask`：日视图中单击时间块或全天事项只选择并更新右侧预览；双击、打开详情按钮或“打开详情”辅助功能动作打开任务详情；原有时间块拖拽、resize、键盘、VoiceOver 与 typed `task.update` 写入保持不变。
- `CalendarView` `.day` 与 `PeopleScheduleCalendarContentView` `.day` 共同使用 `PlannerCalendarDayWorkspace`；`.week/.multiDay/.month/.year/.agenda` 仍走各自原有投影。
- 更新 `docs/specs/ui.md`：`UI-PPL-051`、`UI-CAL-015`、`UI-CAL-016`、`QA-UI-029`。
- AX 审计首次发现 `calendar-day-inspector-today` 热区为 20×13；已改为至少 44×32 并重新审计通过。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 人员排期 · 日（Light） | ![People day before](before/people-day-before.png) | ![People day light](after/people-day-light.png) |
| 人员排期 · 日（Dark / 已选择事项） | 同上 | ![People day selected](after/people-day-selected-dark.png) |
| 共享日历 · 日（Light） | ![Calendar day before](before/calendar-day-before.png) | ![Calendar day light](after/calendar-day-light.png) |
| 共享日历 · 日（Dark） | 同上 | ![Calendar day dark](after/calendar-day-dark.png) |
| 共享日历 · 日（Accessibility 3） | 同上 | ![Calendar day AX3](after/calendar-day-ax3.png) |

Before 截图使用用户提供的原始人员排期日视图问题截图，以及 #477 合并后的整页时间轴基线；After 截图来自真实 PostgreSQL + FFI Debug App，`KSHIFT_NOW=2026-12-19T02:00:00Z`（Asia/Shanghai 10:00），项目 `Calendar Time Blocks` Revision 12。

## 真实 App 与 AX 审计

| 审计 | 元素数 | 结果 |
| --- | ---: | --- |
| 共享日历 · 日（regular） | 352 | PASS — 0 issues / 0 duplicate identifiers |
| 人员排期 · 日（regular） | 361 | PASS — 0 issues / 0 duplicate identifiers |
| 共享日历 · 日（Accessibility 3） | 352 | PASS — 0 issues / 0 duplicate identifiers |

审计文件：[calendar-day.json](ax/calendar-day.json)、[people-day.json](ax/people-day.json)、[calendar-day-ax3.json](ax/calendar-day-ax3.json)。

真实 App 人工走查还验证了：

- 人员排期日视图与日历日视图均显示时辰表、当前时间线与右侧迷你月历 / 详情栏。
- 点击 `Ship brief` 只更新右侧详情栏，不直接弹出任务 Sheet；`打开详情` / `编辑时间块` 入口正确出现。
- 迷你月历选择 `Dec 20` 后，左侧时间轴切换为 Dec 20，跨午夜 `Schedule launch window` 显示为次日续段，右侧摘要同步为 2 项。
- 原有 `.week / .multiDay / .month / .year / .agenda` 分支未改动。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `swift test --filter 'ToolbarCompositionTests|CalendarTimeBlockTests'` | PASS — 29 passed |
| `KSHIFT_FFI_PATH=... swift test` | PASS — Core 285 passed / 13 skipped；FFI 5；Adapter 6；Swift Testing 7 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 703 unique rule IDs / rule texts |
| `python3 scripts/check_docs.py` | PASS — 263 Markdown files / 18 JSON / 260 unique slugs |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 508` | PASS — 0 errors / 0 warnings |
| 真实 App AX audit | PASS — 日历日 352 / 人员排期日 361 / 日历日 AX3 352，全部 0 issues / 0 duplicate identifiers |

完整命令摘要见 [verification-summary.txt](commands/verification-summary.txt)。

## 证据边界与未运行项

- iOS Debug build 通过；iOS Simulator 上的紧凑详情 Sheet 点击与物理设备 VoiceOver 未人工运行；紧凑回退已由 SwiftUI 结构与共享视图路径覆盖，macOS regular 日视图已做真实 App / AX 走查。
- 真实 App 的拖拽移动 / resize 本轮未重新做鼠标走查；时间块写入语义未改，继续由 `CalendarTimeBlockTests` 与 #477 证据覆盖。
- 本 Bug 不修改 Rust / Server / PostgreSQL / capability catalog；只修改共享 SwiftUI 与 `ui.md` 规则。Catalog SHA-256 保持 `0ea580b9d1f5076809e9c4c57e1f4afd64b02b0c61b070779a84839072e6b01d`。
