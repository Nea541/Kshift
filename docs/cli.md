---
slug: /cli
title: Kshift CLI
type: reference
status: active
updated: "2026-12-01"
keywords:
  - CLI
  - capability
  - 只读
  - gRPC
  - TLS
description: 说明 Kshift 只读 CLI 的能力发现、调用、配置、输出、错误和验收入口。
---

# Kshift CLI

> 结论：`kshift-cli` 是 headless capability adapter。它按 canonical catalog 做 fail-closed typed dispatch，通过共享 `kshift-client` 调用正式 gRPC/Core Runtime 路径，不直连数据库，也不复制 MCP 或 server 的业务规则。

## 构建与能力发现

```sh
cargo build --locked -p kshift-cli
./target/debug/kshift-cli capabilities --compact
./target/debug/kshift-cli capabilities --compact --read-only
```

不带过滤条件时，`capabilities --compact` 与 [`capabilities/catalog.v1.json`](../capabilities/catalog.v1.json) 的 JSON 语义完全一致。`--read-only` 只保留 `effect: read` 的 capability。

## 首批只读能力

| Capability | 输入要点 | 说明 |
| --- | --- | --- |
| `project.list` | `{}` | 列出认证身份可见的项目 |
| `project.overview` | `project_id` | 返回紧凑项目摘要和 revision |
| `task.search` | `project_id`、可选 `query` / `limit` | 大小写不敏感的有限结果搜索 |
| `task.get` | `project_id`、`task_id` | 返回单个任务摘要和 entity version |
| `mindmap.get` | `project_id`、可选 `node_limit` | 返回 revision-pinned 任务导图投影 |

```sh
kshift-cli call project.list
kshift-cli call project.overview --input '{"project_id":"11111111-2222-4333-8444-555555555555"}'
kshift-cli call task.search --input-file query.json
kshift-cli call mindmap.get --input-file -
```

`--input` 与 `--input-file` 互斥。输入必须是单个 JSON object，最大 1 MiB；文件在读取前检查大小，`--input-file -` 从 stdin 读取且可被 Ctrl-C 取消。未提供输入时使用 `{}`，只有 Schema 不要求字段的能力可以成功。

所有 catalog 输入约束在创建 client 和联网前完成校验，包括 required、UUID、query 长度、`limit` 和 `node_limit` 范围；显式 `null` 不作为缺省值。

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

未登记、未启用或没有 dispatch 的能力不会被动态反射调用。`--read-only` 会在创建 client 和发起网络请求前拒绝 `write` 或 `destructive` 能力。

首版不提供 `task.update`、删除、批量更新、成员管理、Plan Depth 写入或 MCP 写工具。

## 输出和退出码

`call` 成功只写一行 JSON 到 stdout：

```json
{"ok":true,"capability":"project.overview","catalog_version":1,"result":{"revision":5,"task_count":1}}
```

失败只写一行结构化 JSON 到 stderr，stdout 为空：

```json
{"ok":false,"capability":"project.overview","error":{"code":"not_found","message":"not found: project","retryable":false}}
```

| 退出码 | 语义 |
| ---: | --- |
| `0` | 成功 |
| `2` | 参数、配置、未知能力、未暴露能力或 read-only 拒绝 |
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
```

`test-cli-contract.sh` 使用 `kshift-client` 的 loopback TLS mock server 验证：

- canonical catalog 输出和 read-only 过滤。
- 5 个只读能力的真实共享 client/gRPC 路径。
- 成功、参数、认证、permission denied、not-found、deadline、文件上限和 cancellation 语义。
- 本地 stdin 读取收到 SIGINT 时返回 `cancelled`。
- CLI 与 MCP 对同一只读能力的结果与错误分类一致性。
- MCP 写工具继续保持 `read_only`。
