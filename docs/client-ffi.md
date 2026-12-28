---
slug: /docs/client-ffi
title: Kshift Rust Client 与 C ABI
type: reference
status: review
updated: "2026-12-28"
keywords:
  - Rust client
  - C ABI
  - FFI
  - TLS gRPC
  - Swift
description: 说明 Kshift Rust client、C ABI、缓存、重试和 Swift 边界。
---

# Kshift Rust Client 与 C ABI

本文记录 Issue #5 的实现边界。Transport、R1 业务类型和 R3 plan-depth boundary 由 Rust workspace 提供。

## 边界

| 层 | 输入 | 输出 | 禁止事项 |
| --- | --- | --- | --- |
| Swift host | JSON command、R3 command、handle、cancel token | JSON snapshot、R3 view、report、event、error | 不接收 protobuf、tonic、SQLx |
| `kshift-ffi` | bounded C slice、opaque token | bounded C buffer、status enum | 不保存 Swift memory |
| `kshift-client` | `domain` command、`kshift.v1` RPC | `domain` snapshot/event | 不执行数据库事务 |
| `kshift-server` | `kshift.v1` RPC | snapshot、event stream、`ErrorDetail` | 不信任客户端 role |

## 运行规则

| 能力 | 规则 |
| --- | --- |
| TLS | 只接受 `https://` endpoint 和 PEM CA |
| Auth | `authorization: Bearer <token>` metadata |
| Deadline | 每次 unary RPC 设置 deadline |
| Cancellation | 调用方通过 cancel token 取消 |
| Retry | 只重试 `Unavailable` 和 `ResourceExhausted` |
| Idempotency | Retry 复用 `(client_id, command_id)` |
| Cache | 最多 3 个项目；128 MiB 预算同时计入 normalized snapshot estimate 与 canonical JSON bytes |
| Gap | 清除项目 cache，发 `reset_required`，再取 snapshot |
| Stream | 有界 queue、heartbeat timeout、jittered backoff |
| Attachment budget | 256 MiB LRU 边界 |
| Unary request | 1 MiB |
| Unary response / snapshot | 16 MiB |
| Single event | 256 KiB |
| Attachment item | 256 MiB |

## Core runtime boundaries

`kshift-server` keeps two shell-neutral ports ahead of the FFI and gRPC shells:

- `CoreGitHubApi` in `crates/kshift-server/src/core_github_api.rs` names all 26 GitHub capabilities, including the four control-plane capabilities that are not yet in the central catalog: `github.connection.configure`, `github.authorization.register`, `github.repository.bind`, and `github.watch`. Every GitHub service entry point delegates authorization to this port before provider I/O.
- `CoreWatchApi` in `crates/kshift-server/src/core_watch_api.rs` owns project event replay, typed reset, heartbeat, bounded channel backpressure, and cancellation. `kshift-client` continues to own reconnect policy and must fetch a fresh snapshot after a reset.
- `GitHubWatchEvent` is the provider-neutral GitHub stream event. The gRPC adapter maps it to `WatchGitHubChangesResponse`; it does not construct protobuf events inside the Core stream.

GitHub mutation authorization still uses the existing durable outbox and worker. The Core port names the individual mutation capability so the future catalog can bind all eight `SubmitGitHubMutation` variants separately.

## Attachment contract

`attachment.add` has a typed request and response in `kshift-contract`:

- Required identity: `client_id`, `command_id`, `project_id`, and `task_id`.
- Required concurrency fields: `expected_project_revision` and `expected_task_version`.
- Byte content is bounded to the existing storage budget (10 MiB) while the wire ceiling remains 256 MiB.
- SHA-256 must match the supplied bytes, and all validation must complete before a transaction or provider call.

Remote `attachment.get` is explicitly `not_applicable`: there is no public remote byte-read endpoint. `kshift_client_cache_attachment` and `kshift_client_get_cached_attachment` remain local cache utilities, not business capabilities. `ContractOnlyAttachmentApi` returns `Unsupported` for add persistence rather than routing bytes through the local cache.

## R3 C ABI

| 函数 | 用途 |
| --- | --- |
| `kshift_client_get_plan_depth_snapshot` | 返回 R3 snapshot 和 server-authoritative actor role |
| `kshift_client_execute_plan_depth_command` | 执行 status 或 rollback command |
| `kshift_client_get_plan_depth_report` | 返回绑定 source revision 的报告和 HTML 投影 |
| `kshift_client_get_github_source_document` | 返回 GitHub 原文、一页 provider-order comments、permission 和 freshness JSON projection |

R3 command 使用 `request_id`、`project_id`、`expected_revision` 和 tagged command。Server 从认证身份取得 actor 和 role。Client 提供的 actor 或 role 不进入 wire request。

```json
{
  "request_id": "99999999-8888-4777-8666-555555555555",
  "project_id": "11111111-2222-4333-8444-555555555555",
  "expected_revision": 7,
  "command": {
    "type": "set_task_status",
    "value": {
      "task_id": "e0000000-0000-4000-8000-000000000001",
      "status": "done",
      "expected_version": 1
    }
  }
}
```

R3 snapshot JSON 不包含 protobuf 或数据库类型。Swift 将 JSON 投影映射为 `KshiftPlanDepthSnapshot`。

## Workspace invite 与 Apple identity C ABI

Issue #632 新增五个 bounded JSON 边界，均返回统一 `KshiftStatus` 与 last-error JSON：

| 函数 | 用途 |
| --- | --- |
| `kshift_client_create_workspace_invite_link` | 创建 7 天单次邀请；原始 `invite_url` 仅在本次响应返回 |
| `kshift_client_list_workspace_invite_links` | 只返回邀请元数据，不包含 token 或 URL |
| `kshift_client_revoke_workspace_invite_link` | 以 Workspace 版本条件撤销未接受邀请 |
| `kshift_client_accept_workspace_invite_link` | 以已认证会话接受邀请；不自动写 `ProjectMember` |
| `kshift_client_sign_in_with_apple` | 把原生 Apple assertion 发送到 `KshiftSyncService` 并返回会话 |

邀请 input JSON 使用严格 snake_case 字段并拒绝未知字段。邀请错误通过 `ErrorDetail.workspace_invite_error` / FFI `workspace_invite_error` 保留 `expired`、`revoked`、`already_accepted` 等稳定值；错误文案不得包含原始 token。Apple 请求、会话凭证与邀请 token 的 Rust/Swift `Debug` 和 `description` 均为脱敏输出；Apple authorization code 不进入自动重试，显式账号关联才附带现有 bearer，新账号登录不附带 bearer。fixtures 使用 synthetic 值，不能作为真实凭据。

## Header

仓库只保留 `include/kshift_ffi.h` 这一份 C ABI header。`crates/kshift-ffi/include/kshift_ffi.h` 旧副本已删除；business export 与 local utility 的分类由 reverse coverage gate 校验。

## C ABI 内存

| 对象 | Owner | 释放方式 |
| --- | --- | --- |
| Client handle | `kshift-ffi` | `kshift_client_destroy` |
| Subscription handle | `kshift-ffi` | `kshift_subscription_destroy` |
| Cancel token | `kshift-ffi` | `kshift_cancel_token_destroy` |
| JSON output | `kshift-ffi` | `kshift_buffer_free` |
| Swift `Data` wrapper | Swift | `Data` deallocator 调用 `kshift_buffer_free`，不再复制大块 JSON |
| Input slice | Swift | FFI 只在调用期间读取 |

Snapshot cache 在插入、事件应用和命令结果应用时维护 canonical JSON。每个条目的预算成本是 snapshot-size estimate 加 canonical JSON length，因此 128 MiB 上限覆盖两种 retained representation。`kshift_client_get_snapshot` 与 `kshift_client_get_cached_snapshot` 直接检查并输出这份有界字节，不再深拷贝 snapshot 后重新序列化；缓存清除和 revision gap 同时丢弃对应 JSON。

## Command JSON

Command envelope 使用 UUID、`expected_project_revision` 和 tagged command。

```json
{
  "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
  "command_id": "99999999-8888-4777-8666-555555555555",
  "project_id": "11111111-2222-4333-8444-555555555555",
  "expected_project_revision": 1,
  "command": {
    "type": "create_task",
    "value": {
      "title": "Ship client",
      "description_markdown": "",
      "status": "todo",
      "priority": "medium",
      "assignee_ids": [],
      "planned_on": "2026-11-13",
      "due_on": "2026-11-20",
      "tags": ["client"],
      "dependency_task_ids": []
    }
  }
}
```

包含 `mutations` 的 `batch_update_tasks` 使用同一 project revision 提交。server 在一个事务内应用全部 mutation。任一版本冲突会回滚整批：

```json
{
  "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
  "command_id": "88888888-7777-4666-8555-444444444444",
  "project_id": "11111111-2222-4333-8444-555555555555",
  "expected_project_revision": 3,
  "command": {
    "type": "batch_update_tasks",
    "value": {
      "mutations": [
        {
          "type": "update_task",
          "value": {
            "task_id": "22222222-2222-4222-8222-222222222222",
            "expected_entity_version": 1,
            "status": "done"
          }
        }
      ]
    }
  }
}
```

`kshift_client_execute_command` 的成功 JSON 包含 `command_id`、新的项目 `revision`、commit event 中的权威任务 `entity_version` 和 event 投影。相同 `(client_id, command_id)` 的幂等重放返回同一结果，不增加 revision 或 outbox event。`update_task` 的 patch 仅允许 `starts_on`、`due_on`、`parent_task_id` 为 `null`；present empty 的 `assignee_ids`、`tags`、`dependency_task_ids` 表示清空。credential 和完整 patch payload 不写入日志。

## 构建

| 产物 | 命令 |
| --- | --- |
| macOS debug static library | `cargo build -p kshift-ffi` |
| macOS/iOS XCFramework | `scripts/build-xcframework.sh` |
| Artifact verification | `scripts/verify-xcframework.sh build/kshift-ffi.xcframework` |
| Swift XCTest | `swift test` |
| Swift C ABI smoke test | `scripts/test-swift-smoke.sh` |

## 未验证项

- iOS 设备安装和运行不在 Issue #5 内。
- Keychain 实现和登录 UI 不在 Issue #5 内。
- 生产签名和 notarization 不在 Issue #5 内。
- R3 附件远程读取不存在，当前为 typed `not_applicable`；`attachment.add` 仅完成契约和 Core port，持久化仍由后续迁移 Task 决定。
