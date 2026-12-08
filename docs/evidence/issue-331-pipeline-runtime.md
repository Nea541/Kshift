---
slug: /evidence/issue-331-pipeline-runtime
title: Issue #331 统一交付流水线只读 Runtime 证据
type: evidence
status: active
updated: "2026-12-08"
owner: "@wyz541"
keywords:
  - delivery pipeline
  - workflow.pipeline.get
  - Core
  - MCP
  - FFI
description: 记录 workflow.pipeline.get 的 Core、gRPC、shared client、FFI 和 MCP 同源实现及测试证据。
---

# Issue #331 统一交付流水线只读 Runtime 证据

结论：`workflow.pipeline.get` 已具备真实可调用的只读 Core/gRPC、shared client、FFI 和 MCP path。所有适配器消费同一个 `DeliveryPipelineSnapshot`，不写 GitHub、workflow、规则、豁免或项目业务状态。

## 实现边界

- Core 从已授权的 GitHub projection、relations、source document/comments、binding freshness 和 workflow baseline/evidence 装配 facts。
- `inferred_node_id` 来自 GitHub surface facts；`effective_node_id` 只沿 `DeliveryPipelineTemplate.transitions` 的 Forward/Close 边计算，不使用节点数组 ordinal 自行推进。
- Template、11 个 Stage、15 个 Node 和 24 条 Forward/Rollback/Close transition 原样进入响应与 result digest。
- inferred 领先 effective 时，`blocked_transition_id` 精确指向 effective 发出的第一条被阻断 Forward/Close Transition。
- GitHub evidence 标记 `GITHUB_FACT` 并绑定 graph 中同一对象；Kshift evidence 标记 `KSHIFT_FACT` 并绑定本地 evidence identity。PASS evidence 必须 fresh、visible 且不晚于 `evaluated_at`。
- 未到达节点的所有规则统一投影为 `WAITING`，不进入顶层 `compliance`、`blockers` 或 `next_conditions`。
- 图中孤立、多主、重复关系、循环、跨 binding、缺失目标和深度/节点上限均有显式隔离结果。
- `provider.group`、`release.*`、`ci.build`、`kshift.acceptance` 等尚无完整生产来源的规则返回 `UNKNOWN`；不会伪造 PASS。
- GitHub/Kshift PASS 必须带完整 evidence identity；`EXTERNAL_CAPABILITY_GAP` 只能为 `UNKNOWN` 或 `WAITING`。
- 当前数据库没有可信 waiver provider，因此 runtime 不注入 waiver，也未伪造任何审批；未来 waiver 必须由合同允许的持久来源提供 `issued_at`、`expires_at`、approver 和 ruleset version。

## 适配器

| Surface | Binding |
| --- | --- |
| gRPC | `DeliveryPipelineService.GetDeliveryPipeline` |
| Core | `CorePipelineApi::get_delivery_pipeline` |
| shared client | `KshiftClient::get_delivery_pipeline` |
| FFI | `kshift_client_get_delivery_pipeline` |
| MCP | `get_delivery_pipeline`，read-only |
| UI | planned；由 #332 实现 |

## 实际测试

```text
cargo test -p kshift-server workflow::pipeline
PASS — 7/7

TEST_DATABASE_URL=postgres://... cargo test -p kshift-server --test pipeline_core_integration
PASS — 1/1

TEST_DATABASE_URL=postgres://... cargo test --workspace --all-targets
PASS — full workspace; 1 existing interactive SwiftUI fixture ignored

cargo fmt --all -- --check
PASS
cargo clippy --workspace --all-targets -- -D warnings
PASS

python3 scripts/check_capability_catalog.py
PASS — 69 capabilities / 47 RPCs

python3 scripts/check_reverse_coverage.py
PASS — 69 capabilities / 47 RPCs / 46 client methods / 57 FFI symbols

./scripts/check-platform-boundaries.sh
PASS — 2 platforms / 61 mappings / 15 exceptions

buf lint
PASS — final #330 contract head b8c9954

buf breaking --against '.git#branch=issue/330-pipeline-contract'
PASS — no Proto change in #331
```

真实 PostgreSQL/TLS 测试覆盖：

- viewer 成功读取，非项目成员返回 `permission_denied`。
- 不支持 ruleset 返回 `failed_precondition`。
- 同 facts/rules 的两次读取得到相同 `result_version` / `result_sha256`。
- gRPC、shared client、FFI 和 MCP 的 normalized snapshot 完全一致。
- MCP `tools/list` 暴露 `get_delivery_pipeline` 且 `readOnlyHint=true`。
- >256 objects 的大型 binding 中，anchor 优先加载；unrelated 对象不进入 projection。
- relation 指向其他 binding 时只保留 external id 并 quarantine 当前 binding 的 source，不读取或序列化目标对象 title/body。
- anchor 仅接受 visible、未 tombstone 的 Discussion / Issue / Pull Request；Repository、Commit 和不可见 Discussion 均返回 `not_found`。
- Source 内容有界：单正文 256 KiB、单对象最多 64 条评论/512 KiB 评论、整次裁决正文+评论总计 2 MiB；超限设置对象/来源 `truncated` 并禁止 PASS。
- 大型 comment/body fixture 的 gRPC 与 MCP 响应均低于 `MAX_UNARY_RESPONSE_BYTES`。
- `crates/kshift-server/.tmpgBHeyz/` 已清理；worktree 中没有残留 `.tmp*` 目录。
- `inferred_node_id=pr_review`、`effective_node_id=permission_plan` 时，未来节点全部为 `WAITING`。
- orphan graph 对象被 quarantine。
- binding 变为 stale 后 compliance 为 `STALE`，不可能为 `COMPLIANT`。
- template 的 11 个 Stage、24 条 Transition、`blocked_transition_id`、evidence source authority 与 truncation/quarantine fail-closed 均通过合同 validator。

## 未验证

- 真实 GitHub sandbox 的完整 Discussion → Issue → PR → CI graph：#334。
- macOS UI 消费与 Before/After：#332。
- 生产持久 waiver provider：当前不存在，runtime 如实返回无 waiver。
- 已在生产库中运行的流水线模板迁移与历史工单兼容性。
