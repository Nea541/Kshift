---
slug: /evidence/issue-476-task-time-block-contract
title: Issue #476 — 扩展任务时间块合同与 Core 持久化
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Time Block
  - Task Contract
  - PostgreSQL
  - FFI
  - Swift
  - Windows
description: 记录 Option A 任务时间块合同、迁移、Core/Server 校验、FFI/Swift/Windows 投影与回归证据。
---

# Issue #476 — 扩展任务时间块合同与 Core 持久化

## 结论

PASS（本地 Rust、PostgreSQL 18.6、Swift、FFI 和静态治理检查完成，等待 PR 合并）。按 Research #474 确认的 Option A，在 `Task` 上增加可选时间块，由 Core/Server 权威校验和持久化；所有适配器读取同一投影。UI 交互由 #477 承接，本 PR 不修改生产界面。

## 合同

- `TaskTimeBlock { start_minute: uint32, duration_minutes: uint32 }`，锚定任务 `planned_on` 的项目时区自然日。
- `start_minute` 为 `0...1439`；`duration_minutes` 为 `15...1440`；两者均为 15 分钟倍数，且总终点不超过次日 24:00。
- 支持跨午夜块；不改变 `planned_on / starts_on / due_on`；`completed` 状态不自动清除时间块。
- `TaskDraft.time_block` 为可选 `TaskTimeBlock`；`TaskPatch.time_block` 使用 `TaskTimeBlockPatch`：缺省保留、`clear=true` 清除、`value` 设置。
- `kshift.v1` additive：`Task` field 19、`TaskDraft` field 12、`TaskPatch` field 12、`TaskSummary` field 12；旧快照和缺失字段解码为无时间块。
- PostgreSQL `kshift.task` 新增可空 `time_block_start_minute` / `time_block_duration_minutes` 及成对、范围约束；迁移不回填、不改既有日期、版本或审计。

## 实现范围

- `proto/kshift/v1/kshift.proto`、`docs/contracts/protocol-v0.1.md`、`docs/specs/domain.md`、`docs/specs/architecture.md`：时间块规则与 additive 合同。
- `crates/kshift-domain`：`TaskTimeBlock`、`Task.time_block`、`TaskPatch.time_block`、创建/更新校验与单元测试。
- `migrations/0021_task_time_block.sql`、`crates/kshift-server`：PostgreSQL 列/约束、snapshot、task summary、命令写入与冲突路径。
- `crates/kshift-client`、`crates/kshift-contract`、`crates/kshift-ffi`：protobuf/JSON command 的 keep/clear/set 映射与 FFI fixture。
- `crates/kshift-core`、`crates/kshift-windows`：Task/TaskSummary 投影的可选时间块与旧 JSON 兼容解码。
- `Sources/KshiftCore`：Swift `TaskTimeBlock`、`TaskItem`、创建/更新命令和 `RustClient` FFI JSON 映射；DemoClient 保留时间块。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `cargo fmt --all -- --check` | PASS |
| `cargo clippy --workspace --all-targets -- -D warnings` | PASS |
| `cargo test --workspace` | PASS（全部 Rust unit/doc tests；数据库集成测试按环境变量跳过） |
| `TEST_DATABASE_URL=postgresql://wyz@127.0.0.1:5432/postgres cargo test -p kshift-server --test migration_integration --test service_integration` | PASS（PostgreSQL 18.6；migration 8 passed，service 15 passed） |
| 时间块专用单元测试 | PASS（domain 3 passed；contract JSON 3 passed；FFI fixture/Windows 兼容测试各 1 passed） |
| `KSHIFT_FFI_PATH=... swift test` | PASS（完整 Swift 测试通过；FFI/Core/UI 测试无失败） |
| `CARGO_HOME=/tmp/kshift-cargo-home ./scripts/test-cli-contract.sh` | PASS — CLI capability/task.update 契约检查通过（exit 0） |
| `swift test --filter ModelEncodingTests` | PASS（11 passed，包含时间块创建/更新/清除与 decode） |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs；新 catalog SHA-256：`0ea580b9d1f5076809e9c4c57e1f4afd64b02b0c61b070779a84839072e6b01d` |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 15 command variants |
| `./scripts/check-platform-boundaries.sh` | PASS |
| `./scripts/check-r0.sh` | PASS |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 476` | PASS — 0 errors / 0 warnings；#476 不再被 #474 阻塞 |

## 兼容与边界

- 旧快照/旧客户端缺失 `time_block` 时保持全天任务行为；既有日期、版本和审计不变。
- 时间块写入走现有 typed command、幂等、实体版本和项目权限路径；客户端不保存第二套事实。
- `kshift-core::PlanTask`（R3 plan-depth）与旧内存 `KshiftStore::TaskItem` 是不携带 `planned_on` 的独立历史投影，不属于生产 `Task` 时间块命令路径；生产 gRPC/Core/FFI/Client/Swift/Windows 投影统一携带 `time_block`。
- 本 PR 不实现 UI；#477 将消费该合同在共享 SwiftUI 中落地日 / 三日 / 周 / 月 / 列表和本地 App 验收。
- PostgreSQL 集成测试使用本机 PostgreSQL 18.6 的临时数据库；尚未运行远端服务或生产环境迁移。
