---
slug: /evidence/issue-547-compact-calendar-travel-block
title: Issue #547 — 紧凑 Calendar 选项、自定义 Repeat/Travel/Alert 与行程时间块
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - TaskRepeatRule
  - TravelTime
  - TaskReminder
  - Apple HIG
  - Calendar
  - TaskEditor
description: 记录紧凑 Calendar 选项行、无默认摘要、预设与自定义编辑、行程时间块及跨层验证证据。
---

# Issue #547 — 紧凑 Calendar 选项、自定义 Repeat/Travel/Alert 与行程时间块

## 结论

Repeat、Travel Time、Alert 三个 Calendar 选项继续保持紧凑单行；未设置时默认摘要统一显示 **`无 / 无 / 无`**。每个原生 Menu 同时提供默认预设与 `自定义…` 编辑入口：Repeat 支持 `每 1–99 天/周/月/年`，Travel Time 支持 5 分钟步进的 `5–1440 分钟`，Alert 支持 5 分钟步进的 `0–10080 分钟`。

Travel Time 已从存储属性扩展为日历表现：timed event 设置行程时间后，时间轴会在事件开始前预留一个独立的只读行程块（例如 `23:00` 事件、提前 `45 分钟`，显示 `22:15–23:00` 行程块）；跨午夜时截断到当天 `00:00`，不重写任务的 `time_block`。月视图、列表视图与全天卡片使用紧凑的汽车徽标提示行程时间。

## Before / After

| 状态 | 结果 | 证据 |
| --- | --- | --- |
| Before | 三个选项显示旧摘要 `不重复 / 无路程 / 不提醒`，没有自定义入口，也没有日历行程块 | [old-calendar-options-row.png](before/old-calendar-options-row.png)（#545 真实 App） |
| After：默认紧凑行 | Repeat / Travel Time / Alert 紧凑放置，默认摘要均为 `无` | [default.png](after/real-app/default.png) |
| After：预设与自定义入口 | 原生 Menu 保留默认选项，并提供 `自定义…` | [repeat-menu.png](after/real-app/repeat-menu.png)、[repeat-custom.png](after/real-app/repeat-custom.png) |
| After：自定义值 | Repeat `每 2 周`、Travel `45 分钟`、Alert `提前 45 分钟` 可保存并重开保持一致 | [travel-custom-45.png](after/real-app/travel-custom-45.png)、[active-custom.png](after/real-app/active-custom.png)、[reopened-custom.png](after/real-app/reopened-custom.png) |
| After：行程时间块 | `23:00–24:00` 事件前显示 `行程 45 分钟` 的独立行程块 | [real-calendar.png](after/real-app/real-calendar.png) |
| After：Visual fixtures | 13 张编辑器夹具 + 8 张日历/详情夹具，覆盖 Light / Dark / Accessibility 3 | [editor](after/fixture/editor/)、[calendar](after/fixture/calendar/) |

## 真实 App 走查

环境：最终 macOS Debug App（`Kshift Dev`，bundled `DemoKshiftClient`），关闭提醒通知干扰。

1. 打开 `Ship brief` 的编辑 Popover，Calendar 选项行显示 `无 / 无 / 无`，AX 标识依次为 `task-repeat`、`task-travel-time`、`task-reminder`。
2. Repeat 菜单包含 `不重复 / 每天 / 每周 / 每月 / 每年 / 自定义…`；选择 `自定义…` 可编辑 `每 2 周`。
3. Travel Time 菜单包含 `无 / 5 / 15 / 30 / 60 / 120 分钟 / 自定义…`；选择自定义 `45` 后，选项行摘要显示 `45 分钟`，保存后重新打开仍为 `45 分钟`。
4. Alert 菜单包含 `无 / 开始时 / 提前 5 / 15 / 30 / 60 / 120 分钟 / 提前 1 天 / 自定义…`；自定义值保存重开一致。
5. 切换到周视图，`Schedule launch window` 为 `23:00–24:00`，配置行程 `45 分钟` 后在事件之前出现 `22:15–23:00` 的独立行程块，AX 描述包含 `行程时间 45 分钟`。
6. 月视图卡片与列表行均出现紧凑行程徽标；日详情检查器显示 `行程 / 提前 45 分钟`。

## 合同、迁移与跨适配器

- `kshift-domain`：`TaskRepeatRule` 增加 `Every { interval, unit }`，规范 wire 值 `every:N:(day|week|month|year)`，N 2–99；N=1 归一为预设。`every:01:*`、`every:0:*`、`every:100:*` 与未知单位被拒绝。
- `proto/kshift/v1/kshift.proto` / `docs/contracts/protocol-v0.1.md`：不新增字段，扩展 `repeat_rule` 允许值，保持 `kshift.v1` additive 兼容。
- `migrations/0024_task_repeat_rule_custom.sql`：更新 `task_repeat_rule_check` 以接受规范自定义值，不改变既有数据与 `SCHEMA_VERSION`。
- `kshift-contract` / `kshift-client` / `kshift-ffi` / `kshift-server` / Windows：统一使用 `wire_value()`，自定义 repeat、travel、alert 完成 JSON/proto/FFI/DDL 往返与非法值 fail-closed。
- Swift：`TaskRepeatRule` Codable 自定义编解码；`TaskReminderScheduler` 未设置摘要统一为 `无`；`TaskEditorView` 紧凑单行、菜单预设、自定义 Popover 与校验；`PlannerCalendarTravelLayout` 生成事件前的只读行程时间块。
- 日历层：`CalendarTimelineView` 在 timed event 之前绘制独立行程块（克制强调色填充、斜线纹理、虚线边界、`car.fill`），不阻断命中；月/列表/全天卡片显示紧凑汽车徽标；日检查器展示行程摘要。

Capability catalog SHA-256：`1aad5259317ec4c76aaa4a7139d8320ff8b02b175200ef6ae32404c8c4e8393f`。

## 检查与证据

| 检查 | 实际结果 |
| --- | --- |
| `cargo fmt --all -- --check` / `cargo clippy --workspace --all-targets --offline -- -D warnings` | PASS |
| `cargo test --workspace --offline`（本机 PostgreSQL） | PASS；migration 11、service 18、domain 30、contract 68、client 15（1 ignored）、FFI 18、Windows 53 |
| `env -u KSHIFT_* make swift-test` | PASS；FFI 5、Core 334（17 skipped）、Adapter 11、Swift Testing 7 |
| `CalendarTravelTimeTests` | PASS；3 / 3 |
| `make mac-build` + 最终增量 xcodebuild | PASS — `** BUILD SUCCEEDED **` |
| iOS Simulator Debug build | PASS — `** BUILD SUCCEEDED **` |
| Visual fixtures | PASS；编辑器 13 PNG、日历/详情 8 PNG |
| External AX audit | PASS — 415 elements / 89 interactive / 0 issues / 0 duplicates / 0 missing |
| R0 / spec / docs / catalog / UI boundaries / reverse coverage / CLI contract / issue relations / `git diff --check` | PASS |

命令记录：[commands/](commands/)。AX JSON：[calendar-options-custom.json](ax/calendar-options-custom.json)。

## 未覆盖与边界

- 实时外部 FFI 测试在清理 ambient `KSHIFT_*` 环境后按设计跳过；真实 App 走查使用 bundled `DemoKshiftClient`，不替代外部服务联调。
- 通知配送需系统授权，自动化走查关闭了本地通知横幅；`TaskReminderScheduler` 双前缀清理与结构断言已有测试覆盖。
- Windows 仅完成 Rust 单元测试，未进行人工交互走查。
- iOS 完成 Simulator Debug build 与共享 SwiftUI 夹具验证，未额外录制真机截图。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-547-compact-calendar-travel-block`
- Branch：`issue/547-compact-calendar-travel-block`
- Issue：#547（Feature #536 子 Issue）
- Decision：#537 / #545
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
