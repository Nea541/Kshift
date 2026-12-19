---
slug: /evidence/issue-493-people-schedule-calendar-views
title: Issue #493 — 人员排期日历式多视图
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - People Schedule
  - Calendar
  - HIG
  - Accessibility
description: 记录人员排期新增年 / 月 / 周 / 日 / 日程 / 多日 / 多周视图与交互的真实 Debug App 证据。
---

# Issue #493 — 人员排期日历式多视图

## 结论

人员排期的单一视图选择器现在统一提供 `时间轴 / 负荷矩阵 / 年 / 月 / 周 / 日 / 日程 / 多日 / 多周`。原有时间轴与负荷矩阵保持不变，七种新增日历式视图复用同一份 filtered task snapshot、项目时区、选中日期、搜索、筛选、排序和密度偏好。

本轮只投影现有任务的自然日范围，没有伪造小时字段。小时级时间块仍由 #474 / #476 / #477 承接。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 视图选择器 | [before/view-menu.png](before/view-menu.png) | [after/view-menu.png](after/view-menu.png) |
| 人员排期默认视图 | [before/timeline.png](before/timeline.png) | [after/timeline.png](after/timeline.png) |

Before 来自 `/Users/wyz/repo/Kshift` 的合并前 Debug App；两次中间合并 #488 / #490 只修改 HTML 交互 Demo。After 来自本 Task 的最终 Debug App，窗口仅包含 Kshift。

## 新增视图

| 模式 | 真实 App 证据 | 行为 |
| --- | --- | --- |
| 年 | [after/year.png](after/year.png) | 12 个 mini-month 总览；点击月份进入月视图，有任务的日期显示状态点 |
| 月 | [after/month.png](after/month.png) | 按项目时区与系统首日的 6×7 网格，日期格直接显示任务与 `+N` overflow |
| 周 | [after/week.png](after/week.png) | 7 个日期列，按人员分组显示任务；空白列提供“新建任务” |
| 日 | [after/day.png](after/day.png) | 单日人员分组列表，任务和人员操作保持在同一内容列宽内 |
| 日程 | [after/agenda.png](after/agenda.png) | 只显示有任务的日期分组，提供当天新增、任务编辑与拖拽改期 |
| 多日 | [after/multi-day.png](after/multi-day.png) | 从选中自然日起连续 3 个日期列，按人员分组 |
| 多周 | [after/multi-week.png](after/multi-week.png) | 从当前周首日起 4×7 日期网格，保持与月视图一致的日期格语义 |
| 日程空态 | [after/agenda-empty.png](after/agenda-empty.png) | 没有任务的范围显示说明和次级“新建任务”按钮 |

## 主题与尺寸

- Dark Mode：[月视图](after/month-dark.png)、[年视图](after/year-dark.png)
- Accessibility 3：[年视图](after/year-accessibility3.png)、[月视图](after/month-accessibility3.png)
- 940×620 窄窗口：[周视图](after/week-940x620.png)、[年视图](after/year-940x620.png)

940×620 下工具区按既有规则回退两行；周正文保持可读列宽并使用内部横向滚动，避免把人员名和任务标题压缩成不可读的缩写。

## 实现

- `PeopleSchedulePresentation` 新增 `year / month / week / day / agenda / multiDay / multiWeek`，保留 `timeline / matrix`，继续用 raw value 持久化，旧偏好可正常解码。
- 各模式拥有独立范围、标题和导航步长：年 1 年、月 1 月、周 1 周、日 1 日、日程 1 月、多日 3 天、多周 4 周；时间轴 / 矩阵继续使用周 / 月周期。
- `PeopleScheduleCalendarLayout` 提供 6×7 月网格、12 个月、4 周、按自然日投影和日程分组；`tasksByDay` 保留调用方排序，使日历视图与共享 `sortOption` 一致。
- 新视图支持点击选日、再次点击/双击进入日视图、年视图点击月份进入月视图、点击任务打开 Quick Edit、悬停任务预览、拖拽改期、拖拽到人员分组改派、日期格新建任务、日期和人员组快捷新建任务。
- 原日期线、负荷矩阵、人员列、状态控制、筛选、搜索、密度和 `moveScheduleTask` / `resizeScheduleTask` 语义不变。
- 视图偏好按 `workspaceID + tabID + projectID` 保存；切换模式保留选中日期。
- AX hit target 与重复 identifier 已逐模式检查；Reduce Transparency / Reduce Motion 使用同一系统语义表达。

## 实际测试

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| Swift 全量测试 | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 265 KshiftCoreTests（13 skipped）、6 Adapter、7 Swift Testing，0 failures |
| macOS Debug build | `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| R0 | `./scripts/check-r0.sh` | PASS |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS — 8 active specs / 647 unique rule IDs |
| Markdown / JSON links | `python3 scripts/check_docs.py` | PASS — 255 Markdown / 18 JSON / 252 unique slugs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 79 mappings / 15 exceptions；fixtures 26 passed |
| Platform capabilities | `python3 scripts/check_platform_capabilities.py` | PASS — 19 surfaces / 4 utilities / 15 UI exceptions；fixtures 11 passed |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |

原始输出：[verification/summary.txt](verification/summary.txt)、[swift-tests.txt](verification/swift-tests.txt)、[macos-build.txt](verification/macos-build.txt)、[ios-build.txt](verification/ios-build.txt)。

`make check-build-governance` 在 clean `main` 的 `f3f3df73` 上也因 `docs/evidence/issue-416-rich-text-live-preview/README.md:95`、`docs/evidence/project-tabs/README.md:75`、`docs/evidence/source-reader/README.md:78` 与 `scripts/live-ui-mcp-scenario.sh:93` 的既有记录失败；这些文件不在本 Task 范围，未在本分支修改。

## Accessibility 与交互证据

- 九种呈现的 external AX audit 全部通过，0 issues、0 duplicate identifiers：
  [时间轴](ax/timeline.json)、[负荷矩阵](ax/matrix.json)、[年](ax/year.json)、[月](ax/month.json)、[周](ax/week.json)、[日](ax/day.json)、[日程](ax/agenda.json)、[多日](ax/multi-day.json)、[多周](ax/multi-week.json)
- 真实 App 交互记录：[interaction-results.json](interaction-results.json)
  - 视图菜单、年→月、月→日、日视图上一周期/今天/下一周期；
  - 点击任务打开 `task-editor-popover`；
  - 月视图拖拽改期，周视图拖入人员分组改派；
  - 周视图按负责人新建任务时，Quick Edit 带出正确负责人和日期；
  - 空日程状态与新建入口。

## 证据边界

- 小时级时间块、重叠轨道和时长缩放未实现；这是本 Task 的非目标，需由 #474 / #476 / #477 的时间块合同承接。
- iOS 已完成 Debug build；未在本 Task 运行 iOS Simulator 的手动视觉验收，macOS 是本次用户验证目标。
- 物理设备 VoiceOver 人工朗读和 Increase Contrast 人工视觉验收未运行；AX audit 已在真实 macOS App 上通过。
- 未修改 Rust Core、FFI、proto、数据库或服务端合同。

## 本地验证入口

当前实现的 Debug App 位于工作树：

`/Users/wyz/repo/_worktrees/Kshift/issue-493-people-schedule-calendar-views/build/DerivedData/Build/Products/Debug/Kshift-macOS.app`

启动时使用 `KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_INITIAL_VIEW_MODE=people_schedule`、`KSHIFT_RESET_PLANNER_VIEW_STATE=1`。本轮最终验证实例保留在 `月` 视图，可直接打开右上方的“月”视图菜单检查其余模式。
