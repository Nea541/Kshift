---
slug: /evidence/issue-538-task-reminder
title: Issue #538 — 任务闹钟提醒：Bell 状态、提前量下拉与本地通知
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - TaskReminder
  - UserNotifications
  - HIG
  - TaskEditor
description: 记录任务提醒字段合同/迁移/FFI 映射、任务编辑器 bell 激活态与提前量原生 Menu、以及本地通知调度策略的证据。
---

# Issue #538 — 任务闹钟提醒：Bell 状态、提前量下拉与本地通知

## 结论

PASS（合同/领域/Server/Client/FFI/Swift/Windows 模型、任务编辑器提醒 Menu、本地通知调度策略、迁移与构建均通过；等待 PR 合并与 `@wyz541` 验收）。

本 Task 响应 Feature #536 与用户反馈：在既有全天 / 非全天时间块和紧凑时长行之上增加闹钟提醒，使用激活/非激活 bell icon，并通过原生下拉 Menu 选择提前量。

## 根因与调整

1. `Task` / `TaskDraft` / `TaskPatch` 原本没有提醒字段，无法跨设备持久化提醒。
2. 新增 additive `reminder_minutes_before`：`Task` field 20、`TaskDraft` field 13、`TaskSummary` field 13；`TaskPatch` field 13 使用 `TaskReminderPatch` 区分 keep / clear / set。合法值 `0...10080` 且为 5 分钟步进。
3. `migrations/0022_task_reminder.sql` 增加 nullable `reminder_minutes_before` 与 `task_reminder_range_check`；既有任务行不回填、不改变 schema version。
4. 任务编辑器排期行下方新增原生「提醒」Menu：
   - 未设置：secondary `bell` + `不提醒`。
   - 已设置：accent `bell.fill` + 对应提前量（如 `提前 15 分钟`）。
   - 下拉列表：`不提醒`、`开始时`、`提前 5 分钟`、`提前 15 分钟`、`提前 30 分钟`、`提前 1 小时`、`提前 2 小时`、`提前 1 天`，当前项带 checkmark；AX 为 `task-reminder`。
5. 新增 `TaskReminderPolicy`：timed 任务按 `planned_on + time_block.start_minute` 锚定，全天任务按 `planned_on` 项目时区 `09:00` 锚定，再减去提前量；不改写任务日期或时间块。
6. `TaskReminderScheduler` 接入 `UserNotifications`：保存带提醒任务时请求授权；同步 pending 请求时先清理旧的 `kshift.task-reminder.*`，只给未完成且触发时间晚于当前时间的任务各添加一条 `UNCalendarNotificationTrigger`。授权拒绝时不篡改权威提醒字段、不伪造送达。
7. `capabilities/catalog.v1.json`、`capabilities/ui-map.v1.json` 与 `task.update` FFI/CLI 输入 fixture 同步扩展；`docs/specs/domain.md`、`architecture.md`、`ui.md` 与协议文档同步更新。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 简约任务编辑器 | 描述区与排期、标签之间无提醒入口；[Before 真实 App](before/editor-without-reminder.png) | 排期与标签之间出现「提醒」行，未设置时为 gray `bell` + `不提醒`；[After 真实 App](after/reminder-inactive-real.png) |
| 提醒 Menu | 无 | 原生 Menu 展示全部提前量并勾选当前项；[真实 App 菜单](after/reminder-menu-real.png) |
| 激活态 | 无 | 选择提前 15 分钟后显示 accent `bell.fill` + `提前 15 分钟`；[真实 App 激活态](after/reminder-active-real.png) |
| Light / Dark / Accessibility 3 | 无提醒字段 | 13 张最终夹具覆盖 inactive / active bell、Light/Dark/Accessibility 3、timed / all-day 与 regular 简约 Sheet；见 [after/fixture](after/fixture/) |

## 真实 App 走查

- 最终统一 macOS Debug App 打开 `+ 新建任务`，Popover 保持 `420×680` 内容尺寸，描述输入区仍为增高后的 `120pt`，提醒行位于排期行之后、标签行之前。
- 未设置提醒时 AX `task-reminder` 的 value 为 `不提醒`，可见 `bell` 为 secondary。
- 打开 Menu 后可见 `不提醒`（带 checkmark）、`开始时`、`提前 5 分钟`、`提前 15 分钟`、`提前 30 分钟`、`提前 1 小时`、`提前 2 小时`、`提前 1 天`。
- 选择 `提前 15 分钟` 后 Menu 收起，AX value 变为 `提前 15 分钟`，可见 `bell.fill` 为 accent，所有排期/标签/footer 控件均无裁切。
- OS 通知授权弹窗只在保存带提醒任务时由 `TaskReminderScheduler.requestAuthorizationIfNeeded()` 请求；本次自动化未代替用户授予系统通知权限，实际系统通知送达需在授权后的人工验收中确认。

## 合同、迁移与跨适配器验证

- `Task`、`TaskDraft`、`TaskPatch` 与 `TaskSummary` 的 proto / domain / client / contract / FFI / Swift / Windows projection 已统一映射。
- `cargo check --workspace --all-targets --offline` PASS。
- `cargo test -p kshift-domain -p kshift-contract -p kshift-core -p kshift-ffi --offline` PASS（包含 reminder 校验、JSON keep/clear/set、FFI fixture 与旧快照兼容）。
- `TaskReminderTests` PASS — 5 tests：提前量列表、timed 锚点、全天 09:00 锚点、draft 计算、旧 JSON 缺失字段兼容。
- migration / service integration reminder 测试已加入并通过本地编译/门禁；真实 PostgreSQL 路径由 CI `postgresql18-integration` 执行。
- `capabilities/catalog.v1.json`、`ui-map.v1.json` 与 `task.update` FFI/CLI fixtures 已同步；新 catalog SHA-256 为 `7cc5079f7d4990528318ba405c128bbe64ea54e9db08d1432215451d153448c0`。

## 构建与 AX

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test`（combined main） | PASS — FFI 5；Core 323（17 skipped，0 failures）；Adapter 11；Swift Testing 7 |
| `ToolbarCompositionTests` | PASS — 30 tests / 0 failures（新增 reminder Menu/icon/policy 结构断言） |
| `TaskReminderTests` | PASS — 5 tests / 0 failures |
| `TaskEditorPriorityLayoutVisualTests` | PASS — 1 test / 0 failures；13 张最终夹具 |
| `make mac-build` | PASS — `** BUILD SUCCEEDED **` |
| `make ios-build` | PASS — `** BUILD SUCCEEDED **` |
| AX audit | PASS — 353 elements / 73 interactive / 0 issues / 0 duplicate IDs / 0 missing IDs |

AX JSON：[ax/editor-reminder-light.json](ax/editor-reminder-light.json)。Expected identifiers：`task-title`、`task-detail-schedule-row`、`task-all-day`、`task-event-start`、`task-event-end`、`task-reminder`、`save-task`。

## 治理检查

| 检查 | 实际结果 |
| --- | --- |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 723 rules |
| `python3 scripts/check_docs.py` | PASS — 277 Markdown / 18 JSON / 274 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 538` | PASS — 1 subject / 0 errors / 0 warnings |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 536` | PASS — Feature / 4 native sub-issues / 0 errors / 0 warnings |
| `git diff --check` | PASS |

## 未覆盖与边界

- 未在人工操作系统 UI 中授予通知权限，因此未捕获系统通知横幅/通知中心实际送达；`TaskReminderPolicy`、`TaskReminderScheduler` 与 `UNCalendarNotificationTrigger` 结构已覆盖，验收时保存带提醒任务并按系统提示授权即可验证。
- 真实 PostgreSQL + FFI live 集成未在本地直接运行；CI `postgresql18-integration` 负责真实数据库验证。
- iOS 真机/System Dark/Accessibility 3 未重复手动捕获；iOS Simulator Debug build 与渲染夹具覆盖。
- Windows gpui 编译兼容，未运行交互；未实现循环规则（由 #539 在 #537 决策后处理）。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-538-task-reminder`
- Branch：`issue/538-task-reminder`
- Base：`origin/main@41c44a3c`（合并 #543 后）
- Feature：#536
- Decision：#537（提醒部分已确认；循环部分仍待决策）
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
