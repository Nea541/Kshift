---
slug: /evidence/issue-545-repeat-travel-alert-row
title: Issue #545 — Repeat / Travel Time / Alert 单行 Calendar 操作栏
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - TaskRepeatRule
  - TravelTime
  - TaskReminder
  - HIG
  - TaskEditor
description: 记录 Repeat / Travel Time / Alert 单行原生 Calendar 操作栏、循环下一实例、路程提醒、合同、迁移与真实 App 验收证据。
---

# Issue #545 — Repeat / Travel Time / Alert 单行 Calendar 操作栏

## 结论

已完成 `repeat_rule` 与 `travel_minutes_before` 的领域、proto、JSON/FFI、client、Core projection、Server、PostgreSQL migration、Swift、Windows model 与 UI 贯通；任务编辑器的常规宽度现已把 **Repeat / Travel Time / Alert** 作为一组原生 Menu 放在同一行，compact 与 Accessibility 回退为独立标签行。完成带循环规则的任务会在同一权威事务中生成下一实例，并保留标题、备注、优先级、负责人、标签、时间块、提醒、路程时间和循环规则。

## Before / After

| 状态 | 结果 | 证据 |
| --- | --- | --- |
| Before | Alert 独占一行，Repeat 与 Travel Time 缺失 | [before/alert-only-row.png](before/alert-only-row.png)（#538 真实 App） |
| After：真实 App | Repeat / Travel Time / Alert 共用一行，原生 Menu + SF Symbol，未激活为 secondary、已激活为 accent | [editor-inactive.png](after/real-app/editor-inactive.png)、[editor-active.png](after/real-app/editor-active.png) |
| After：三个菜单 | Repeat / Travel / Alert 使用原生 checkmark 菜单项；Alert 保持 8 个提前量 | [repeat-menu.png](after/real-app/repeat-menu.png)、[travel-menu.png](after/real-app/travel-menu.png)、[alert-menu.png](after/real-app/alert-menu.png) |
| 保存与重开 | `每周 / 30 分钟 / 提前 15 分钟` 保存后重新打开保持一致 | [reopened-active.png](after/real-app/reopened-active.png) |
| 完成生成下一实例 | 完成任务后任务数 6 → 7；下一周显示新实例 `2026-12-29 至 2027-01-01`，状态为待处理，并保留三个设置 | [next-week-occurrence.png](after/real-app/next-week-occurrence.png)、[next-occurrence-editor.png](after/real-app/next-occurrence-editor.png) |
| Light / Dark / Accessibility 3 | 13 张渲染夹具覆盖 inactive / active、timed / all-day、compact / detail / Sheet；Accessibility 3 使用独立标签行 | [after/fixture](after/fixture/) |

## 真实 App 走查

环境：最终 macOS Debug App（`Kshift Dev`，bundled `DemoKshiftClient`），`KSHIFT_DISABLE_REMINDER_NOTIFICATIONS=1`。

1. 打开 `Schedule launch window`，AX tree 出现 `task-calendar-options-row`，其中依次为 `task-repeat`、`task-travel-time`、`task-reminder`。
2. Repeat 菜单列出 `不重复 / 每天 / 每周 / 每月 / 每年`，初始 `不重复` 带原生 checkmark；选择 `每周` 后 AX value 更新为 `每周`。
3. Travel Time 菜单列出 `无路程 / 5 分钟 / 15 分钟 / 30 分钟 / 1 小时 / 2 小时`；选择 `30 分钟`。
4. Alert 菜单列出 `不提醒 / 开始时 / 提前 5 分钟 / 提前 15 分钟 / 提前 30 分钟 / 提前 1 小时 / 提前 2 小时 / 提前 1 天`；选择 `提前 15 分钟`。
5. 保存后 revision 8 → 9；重新打开任务，三个菜单 value 保持 `每周 / 30 分钟 / 提前 15 分钟`。
6. 将状态改为 `已完成` 并保存，revision 9 → 10，人物排期任务数 6 → 7；切到下一周可见新的 `待处理` 实例，日期推进到 `2026-12-29 至 2027-01-01`，重新打开新实例仍保留循环/路程/提醒设置。

## 合同、迁移与跨适配器

- `proto/kshift/v1/kshift.proto`：`Task` fields 21/22、`TaskDraft` 14/15、`TaskSummary` 14/15、`TaskPatch` 14/15 与两个 oneof patch。
- `kshift-domain`：`TaskRepeatRule::{Daily, Weekly, Monthly, Yearly}`、合法性校验、自然日期推进（月末/闰日收敛）、确定性下一实例身份与 `next_recurring_task`。
- `kshift-contract` / `kshift-client` / `kshift-ffi`：proto/JSON keep-clear-set、protobuf 映射、无效值 fail closed；FFI/CLI `task.update` fixture 已同步。
- `kshift-server`：创建/更新/读取/锁行/summary/批量写/R3 plan preserve 均携带字段；完成循环任务时在同一事务返回 `TaskUpdated + TaskCreated`，并使用稳定 ID 防止重开重试重复生成。
- `migrations/0023_task_repeat_travel.sql`：nullable `repeat_rule text`、`travel_minutes_before smallint` 与枚举/`5...1440`/`% 5 = 0` CHECK；旧数据不回填。
- Swift：`TaskRepeatRule`、`TaskItem` / command / FFI JSON / DemoClient / AppModel draft 保存清除语义、`TaskReminderScheduler`（Alert 与出发提醒分别调度和清理）已更新。
- Windows：`Task` projection 增加两字段并通过 workspace/model tests。

Capability catalog SHA-256：`6913270e3c26030fd85268aed29bcfc87861d9ddc2f3a9add3c08b1556125c28`。

## 检查与证据

| 检查 | 实际结果 |
| --- | --- |
| `cargo fmt --all -- --check` / `cargo clippy --workspace --all-targets --offline -- -D warnings` | PASS |
| `cargo test --workspace --offline`（`TEST_DATABASE_URL` 指向本机 PostgreSQL 18.6） | PASS；migration 10、service integration 18、domain 30、contract 68、client 15（1 ignored）、FFI 18、Windows 53 |
| `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS；FFI 5、Core 329（17 skipped）、Adapter 11、Swift Testing 7 |
| Swift Calendar options 相关测试 | `TaskReminderTests` 10 / 0；`ToolbarCompositionTests` 31 / 0 |
| `TaskEditorPriorityLayoutVisualTests` | PASS；1 test / 13 PNG |
| `make mac-build` + final AX-fix `xcodebuild` | PASS — `** BUILD SUCCEEDED **` |
| `make ios-build` + final AX-fix `xcodebuild` | PASS — `** BUILD SUCCEEDED **` |
| External AX audit | PASS — 364 elements / 67 interactive / 0 issues / 0 duplicate / 0 missing |
| `check-r0.sh`、spec governance、docs、catalog、UI boundaries、reverse coverage、CLI contract、issue relations、`git diff --check` | PASS |

AX JSON：[ax/editor-calendar-options.json](ax/editor-calendar-options.json)。

## 未覆盖与边界

- 自动真实 App 走查关闭了本地通知调度，未代替用户授予系统通知权限，因此没有捕获系统通知横幅；`TaskReminderPolicy` / `TaskTravelPolicy` 锚点、`TaskReminderScheduler` 双前缀 pending 清理和本地通知结构已有测试与结构断言，实际配送需授权后在系统通知中心确认。
- Windows gpui 仅完成编译与单元测试，未进行人工交互走查。
- iOS 完成 Simulator Debug build 与共享 SwiftUI 夹具验证，未额外录制 iOS 真机/System 级截图。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-545-repeat-travel-alert-row`
- Branch：`issue/545-repeat-travel-alert-row`
- Issue：#545（Feature #536 子 Issue）
- Decision：#537（提醒已确认；本轮按用户确认补齐 repeat / travel time / alert 单行）
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
