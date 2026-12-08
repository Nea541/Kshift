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
- Template、11 个 Stage、15 个 Node 和 24 条 Forward/Rollback/Close transition 原样进入响应与 result digest。当前 effective 路径只消费合同声明的 Forward/Close 边；10 条 Rollback 边仅序列化并由合同 validator 校验，不会把 gate clamp 推导成 Rollback，也没有在 Core 另造状态机。
- inferred 领先 effective 时，`blocked_transition_id` 精确指向 effective 发出的第一条被阻断 Forward/Close Transition。
- GitHub evidence 标记 `GITHUB_FACT` 并绑定 graph 中同一对象；`GRAPH-064` 与 `FRESH-072` 等 Kshift 规则生成稳定的本地 `KSHIFT_FACT` evidence identity。PASS evidence 必须 fresh、visible 且不晚于 `evaluated_at`；非 PASS 结果保留 stale/inaccessible evidence 供解释缺口。
- 正文与评论的 `fetched_at` 参与 freshness 计算，同时进入 evidence observed time；旧正文或旧评论不能满足 PASS。
- Discussion/Issue/PR 的文本规则只读 body，不读取 title；对象保留 body source presence/kind。body 未拉取为 `UNKNOWN`，已拉取的空正文或不匹配为 `FAIL`。评论同样区分未拉取 `UNKNOWN` 与已拉取空评论 `FAIL`。
- 未到达节点的所有规则统一投影为 `WAITING`，不进入顶层 `compliance`、`blockers` 或 `next_conditions`。
- 图中孤立、多主、重复关系、循环、跨 binding、缺失目标和深度/节点上限均有显式隔离结果；到达深度上限后仍会检查 frontier，存在未展开邻居时设置 `truncated/quarantine`，不会静默丢弃第 17 层。
- 子 Issue anchor 会沿唯一 `parent_of` 链解析根主 Issue；多父、循环或无法唯一解析时 fail closed。
- 多 Discussion 兄弟、多主 Issue、多个 current/historical PR、PR 关联多个 Issue、主 Issue 下并行 child Issue 均不再 first-wins；并行 child 不聚合时显式 quarantine/truncate。
- graph quarantine/truncation 是 surface fact；若它原本落在 future `WAITING` 区间，推断位置会推进到 `GRAPH-064` 节点，确保完整 snapshot 不因 graph gap 保持 Compliant。
- `provider.group`、`release.*`、`ci.build`、`kshift.acceptance` 等尚无完整生产来源的规则返回 `UNKNOWN`；不会伪造 PASS。
- GitHub/Kshift PASS 必须带完整 evidence identity；`EXTERNAL_CAPABILITY_GAP` 只能为 `UNKNOWN` 或 `WAITING`。
- 当前数据库没有可信 waiver provider，因此 runtime 不注入 waiver，也未伪造任何审批；未来 waiver 必须由合同允许的持久来源提供 `issued_at`、`expires_at`、approver 和 ruleset version。
- 一次裁决的 project、permission、anchor、graph、source content 和 workflow 读取在同一个 PostgreSQL `REPEATABLE READ READ ONLY` transaction 中完成。
- Workflow 只按 anchor Discussion external ID 精确读取；>8 个无关 workflow 不会挤掉 anchor，也不会改变 result digest。
- Workflow evidence freshness 使用最近 attestation `recorded_at` 与 provider freshness budget；缺失时间或过期证据不得 PASS。
- MCP 结果统一受 16 MiB envelope 限制；大结果省略重复 text mirror，仅保留 bounded `structuredContent`，防止 text+structured 双份放大约 2 倍。
- 标题、URL、metadata、正文/评论、workflow snapshot、workflow 文本/evidence 数量及最终 snapshot JSON 均有明确上限；超限 fail closed，MCP/FFI 不会构造无界响应。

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
PASS — 23/23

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
PASS — #330 contract head ca34289

buf breaking --against '.git#branch=issue/330-pipeline-contract'
PASS — no Proto change in #331
```

真实 PostgreSQL/TLS 测试覆盖：

- viewer 成功读取，非项目成员返回 `permission_denied`。
- 不支持 ruleset 返回 `failed_precondition`。
- 同 facts/rules 的两次读取得到相同 `result_version` / `result_sha256`。
- gRPC、shared client、FFI 和 MCP 的 normalized snapshot 完全一致。
- canonical MCP/FFI fixture 是合法 `GetDeliveryPipelineResponse`；测试将真实 PostgreSQL/TLS runtime 输出仅归一化 `evaluated_at` 后，与实际 FFI/MCP fixture 字节比较。
- MCP `tools/list` 暴露 `get_delivery_pipeline` 且 `readOnlyHint=true`。
- >256 objects 的大型 binding 中，anchor 优先加载；unrelated 对象不进入 projection。
- relation 指向其他 binding 时只保留 external id 并 quarantine 当前 binding 的 source，不读取或序列化目标对象 title/body。
- anchor 仅接受 visible、未 tombstone 的 Discussion / Issue / Pull Request；Repository、Commit 和不可见 Discussion 均返回 `not_found`。
- Source 内容有界：单正文 256 KiB、单对象最多 64 条评论/512 KiB 评论、整次裁决正文+评论总计 2 MiB；超限设置对象/来源 `truncated` 并禁止 PASS。
- 文档/评论 `fetched_at` 过期会产生 `STALE` 且保留 evidence；stale 不会显示为 PASS 或 COMPLIANT。
- title/URL/metadata 超预算会让对象和来源 truncated，已到达规则不得 PASS；>2 MiB workflow snapshot 返回 invalid workflow evidence，而不是把无效内容投影成通过。
- 大型 comment/body fixture 的 gRPC 与 MCP 响应均低于 `MAX_UNARY_RESPONSE_BYTES`。
- `crates/kshift-server/.tmpgBHeyz/` 已清理；worktree 中没有残留 `.tmp*` 目录。
- `inferred_node_id=pr_review`、`effective_node_id=permission_plan` 时，未来节点全部为 `WAITING`。
- orphan graph 对象被 quarantine。
- binding、source document、source comment 和 workflow attestation 变 stale 后 compliance 非 `COMPLIANT`；stale evidence 保留。
- >8 workflow fixture 只有 anchor workflow 参与裁决，修改无关 workflow 不改变 digest。
- title 含关键词但 body source 缺失必须 `UNKNOWN`；body 为空或不匹配必须 `FAIL`；真实 body 才可 PASS。
- 未拉取评论为 `UNKNOWN`，已拉取空评论为空匹配 `FAIL`。
- 双 child Issue 各自带 current PR/Discussion 时整组 graph isolation，不允许并行链路被静默忽略。
- child Issue anchor 能读取根主 Issue 的 non-goal/permission 字段。
- FFI outsider 请求返回 `KSHIFT_STATUS_PERMISSION_DENIED` 与 `permission_denied` payload。
- MCP stale + graph 投影与 gRPC snapshot 一致，包含 truncated/quarantined graph、blockers，并低于 envelope budget。
- template 的 11 个 Stage、24 条 Transition、`blocked_transition_id`、evidence source authority 与 truncation/quarantine fail-closed 均通过合同 validator。
- `GRAPH-064`、`FRESH-072` 的 KSHIFT_FACT PASS 回归通过；Graph/CrossEntity 在深度、节点或内容截断时不得 PASS。
- 旧 merged PR + 当前 PR、多主 Issue、多 Discussion、Review `external_updated_at` 时序均有回归。
- Repository、Commit 和不可见 Discussion anchor 均按 `not_found` 验证；项目成员权限按 `permission_denied` 验证。

## 未验证

- 真实 GitHub sandbox 的完整 Discussion → Issue → PR → CI graph：#334。
- macOS UI 消费与 Before/After：#332。
- 生产持久 waiver provider：当前不存在，runtime 如实返回无 waiver。
- 已在生产库中运行的流水线模板迁移与历史工单兼容性。
