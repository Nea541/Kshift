---
slug: /cli
title: Kshift CLI
type: reference
status: active
updated: "2026-12-02"
keywords:
  - CLI
  - capability
  - 写闭环
  - gRPC
  - TLS
description: 说明 Kshift CLI 的能力发现、只读调用、确认式写入、输出、错误和验收入口。
---

# Kshift CLI

> 结论：`kshift-cli` 是 headless capability adapter。它按 canonical catalog 做 fail-closed typed dispatch，通过共享 `kshift-client` 调用正式 gRPC/Core Runtime 路径；写能力还要求显式 `--confirm`。CLI 不直连数据库，也不复制 MCP 或 server 的业务规则。

## 构建与能力发现

```sh
cargo build --locked -p kshift-cli
./target/debug/kshift-cli capabilities --compact
./target/debug/kshift-cli capabilities --compact --read-only
```

不带过滤条件时，`capabilities --compact` 与 [`capabilities/catalog.v1.json`](../capabilities/catalog.v1.json) 的 JSON 语义完全一致。`--read-only` 只保留 `effect: read` 的 capability。

## 当前能力

| Capability | 输入要点 | 说明 |
| --- | --- | --- |
| `project.list` | `{}` | 列出认证身份可见的项目 |
| `project.overview` | `project_id` | 返回紧凑项目摘要和 revision |
| `task.search` | `project_id`、可选 `query` / `limit` | 大小写不敏感的有限结果搜索 |
| `task.get` | `project_id`、`task_id` | 返回单个任务摘要和 entity version |
| `mindmap.get` | `project_id`、可选 `node_limit` | 返回 revision-pinned 任务导图投影 |
| `task.update` | `client_id`、`command_id`、`project_id`、`expected_project_revision`、`task_id`、`expected_entity_version`、`patch` | 通过 Core API 更新一个任务，并要求 `--confirm` |
| `project.create` | `client_id`、`command_id`、`project_id`、`name`、`time_zone` | 创建项目；写命令要求 `--confirm` |
| `project.member.add` | `client_id`、`command_id`、`project_id`、`expected_project_revision`、`user_id`、`role` | 添加或更新项目成员；要求 `--confirm` |
| `task.create` | `client_id`、`command_id`、`project_id`、`expected_project_revision`、`draft` | 创建任务；task id 由 command id 确定，重试保持幂等，要求 `--confirm` |
| `task.delete` | `client_id`、`command_id`、`project_id`、`task_id`、`expected_entity_version` | 删除任务；要求 `--confirm` |
| `task.batch_update` | `client_id`、`command_id`、`project_id`、`expected_project_revision`、`mutations` | 原子批量任务变更；要求 `--confirm` |
| `project.audit` | `project_id` | 返回 revision-bound 项目审计投影 |
| `task.history` | `project_id`、`task_id` | 返回从项目审计派生的任务历史 |

```sh
kshift-cli call project.list
kshift-cli call project.overview --input '{"project_id":"11111111-2222-4333-8444-555555555555"}'
kshift-cli call task.search --input-file query.json
kshift-cli call mindmap.get --input-file -
kshift-cli call task.update --input-file update.json --confirm
```

`--input` 与 `--input-file` 互斥。输入必须是单个 JSON object，最大 1 MiB；文件在读取前检查大小，`--input-file -` 从 stdin 读取且可被 Ctrl-C 取消。未提供输入时使用 `{}`，只有 Schema 不要求字段的能力可以成功。

所有 catalog 输入约束在创建 client 和联网前完成校验，包括 required、UUID、query 长度、`limit`/`node_limit` 范围、写命令的 project/entity version、patch 字段名和字段值格式。`task.update` 的 `patch` 保留 absent、`null`、value 三种语义；只有 `starts_on`、`due_on`、`parent_task_id` 允许显式 `null`，其他字段为 `null` 时返回 `invalid_argument`。空数组是有效值，用于清空 `assignee_ids`、`tags` 或 `dependency_task_ids`。status/priority 使用固定 enum，日期字段使用 `YYYY-MM-DD`，未知 patch 字段直接拒绝。

## 环境配置

CLI 沿用 MCP 的连接变量：

| 变量 | 必填 | 用途 |
| --- | --- | --- |
| `KSHIFT_ENDPOINT` | 是 | 内网 HTTPS endpoint |
| `KSHIFT_CA_PATH` | 是 | 内部 CA PEM 文件 |
| `KSHIFT_TOKEN` | 是 | bearer token，只从环境读取 |
| `KSHIFT_TLS_DOMAIN` | 否 | TLS server name 覆盖 |
| `KSHIFT_CLI_DEADLINE_MS` | 否 | 默认 deadline，范围 `1..=300000`，默认 `10000` |

token 不接受命令行参数，不写入 stdout、stderr 或文档示例值。

```sh
export KSHIFT_ENDPOINT='https://kshift.internal:8443'
export KSHIFT_CA_PATH='/absolute/path/to/ca.pem'
export KSHIFT_TOKEN='agent-scoped-token'
```

`--deadline-ms` 覆盖 `KSHIFT_CLI_DEADLINE_MS`。Ctrl-C 会通过共享 client 的 cancellation token 取消进行中的调用。

## 调用边界

`call` 只接受同时满足以下条件的能力：

- 在 canonical catalog 中存在。
- `status: active`。
- `exposure.cli: active`。
- `bindings.cli_dispatch` 对应真实 typed dispatch。

未登记、未启用或没有 dispatch 的能力不会被动态反射调用。`cli_dispatch` 必须与 capability id 一致。`--read-only` 会在创建 client 和发起网络请求前拒绝 `write` 或 `destructive` 能力。

当前开放 `task.update`、`project.create`、`project.member.add`、`task.create`、`task.delete` 和 `task.batch_update` 写能力。所有写命令都需要 `--confirm`；MCP 写工具继续不开放。

## 写命令确认

所有写能力必须显式传入 `--confirm`。没有确认时 CLI 在读取连接配置、创建 client 或发网络请求之前返回 `confirmation_required`，退出码为 `2`。只读能力不接受 `--confirm`；`--read-only` 优先拒绝写能力。

除 `project.create` 外，写请求必须携带适用的非零 `expected_project_revision`；task create/batch 还要求由 domain 强制的 project revision。`expected_project_revision` 防止覆盖已前进的项目 revision，`expected_entity_version` 防止覆盖已前进的任务版本。同一个 `(client_id, command_id)` 重放由 server 的幂等结果返回，不增加 project revision 或 outbox event。

成功结果包含：

- `command_id`。
- 新的项目 `revision`。
- commit event 中权威任务的 `entity_version`。
- 标准 event 投影。

冲突错误保留当前 project revision 或 entity version，便于调用者 refresh 后重试。token 只从环境读取，不写入参数、stdout、stderr 或验收证据。

## 输出和退出码

`call` 成功只写一行 JSON 到 stdout：

```json
{"ok":true,"capability":"project.overview","catalog_version":1,"result":{"revision":5,"task_count":1}}
```

写命令结果示例：

```json
{"ok":true,"capability":"task.update","catalog_version":1,"result":{"command_id":"33333333-3333-4333-8333-333333333333","revision":6,"entity_version":2,"event":{}}}
```

失败只写一行结构化 JSON 到 stderr，stdout 为空：

```json
{"ok":false,"capability":"project.overview","error":{"code":"not_found","message":"not found: project","retryable":false}}
```

| 退出码 | 语义 |
| ---: | --- |
| `0` | 成功 |
| `2` | 参数、配置、未知能力、未暴露能力、缺少确认或 read-only 拒绝 |
| `3` | 认证失败 |
| `4` | 项目授权失败 |
| `5` | 实体不存在 |
| `6` | 冲突、revision reset 或前置条件失败 |
| `7` | 不可用、资源上限或 deadline exceeded |
| `8` | 内部或协议错误 |
| `130` | Ctrl-C 或主动取消 |

## 验收入口

```sh
cargo test --locked -p kshift-cli
scripts/test-cli-contract.sh
TEST_DATABASE_URL='<disposable-postgresql-18-maintenance-db>' \
  cargo test --locked -p kshift-server --test cli_write_conformance
```

`test-cli-contract.sh` 使用 `kshift-client` 的 loopback TLS mock server 验证：

- canonical catalog 输出和 read-only 过滤。
- 5 个只读能力和 `task.update` 的真实共享 client/gRPC 路径。
- 写命令缺少 `--confirm` 时在联网前拒绝，确认后成功更新。
- 成功、参数、认证、permission denied、not-found、deadline、文件上限和 cancellation 语义。
- 本地 stdin 读取收到 SIGINT 时返回 `cancelled`。
- CLI 与 MCP 对同一只读能力的结果与错误分类一致性。
- MCP 写工具继续保持 `read_only`。

`cli_write_conformance` 使用真实 PostgreSQL 18、TLS gRPC server、Core API、gRPC、FFI 和 CLI 验证写语义，包括幂等重放、project revision 冲突、entity version 冲突、权限拒绝、deadline、取消以及 token 不进入输出。Project/Task 命令族共享同一 command DTO 和 domain validation。
