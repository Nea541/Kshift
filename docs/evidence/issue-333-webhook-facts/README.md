---
slug: /evidence/issue-333-webhook-facts
title: GitHub Webhook 事实事件流交付证据
type: evidence
status: active
updated: "2026-12-08"
keywords:
  - GitHub
  - webhook
  - PostgreSQL
  - reconciliation
description: Issue #333 的签名 Webhook、幂等 delivery、乱序收敛、巡检兜底和可观测性证据。
---

# GitHub Webhook 事实事件流交付证据

## 基线

- Issue：`#333`
- Base：`origin/main @ 47f3d133e27cb28d87ba2100bf315aa79ac1086a`；#330 合同已由 PR #335 squash merge 进入 main
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-333-webhook-facts`
- Branch：`issue/333-webhook-facts`
- 产品边界：Kshift 只接收并裁决 GitHub 事实，不新增 GitHub 写权限、Merge、发布或自动修复。#333 不构造或改写 pipeline snapshot；truncation、quarantine、evidence authority 和 blocked transition 由 #331 按冻结合同计算。

## 实际验证

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| Webhook 单元测试 | `cargo test -p kshift-server github::webhook::tests --lib` | PASS；5/5 |
| Webhook TLS + PostgreSQL | `TEST_DATABASE_URL=postgresql://wyz@localhost/postgres cargo test -p kshift-server --test github_webhook_integration -- --nocapture` | PASS；7/7 |
| 现有 GitHub polling/Source Reader 回归 | `TEST_DATABASE_URL=postgresql://wyz@localhost/postgres cargo test -p kshift-server --test github_sync_integration -- --nocapture` | PASS；6/6 |
| Migration 回归 | `TEST_DATABASE_URL=postgresql://wyz@localhost/postgres cargo test -p kshift-server --test migration_integration -- --nocapture` | PASS；1/1 |
| Rust workspace | `cargo test --workspace` | PASS；320 passed、0 failed、1 既有交互 fixture ignored |
| Clippy | `cargo clippy -p kshift-server --all-targets -- -D warnings` | PASS |
| Format | `cargo fmt --all -- --check` | PASS |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS；69 capabilities、47 RPCs，未新增产品能力 |
| UI/platform boundary | `./scripts/check-platform-boundaries.sh` | PASS |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| Buf | `buf lint && buf breaking --against '.git#branch=origin/issue-330-pipeline-contract'` | PASS |
| Patch whitespace | `git diff --check` | PASS |

## 覆盖行为

- TLS Webhook listener 使用与 gRPC 相同的证书和独立 bind address；非 TLS 仅允许显式 local/dev `allow-insecure` 且 gRPC/webhook 都是 loopback。
- 缺 secret 返回 `503`；无效 HMAC 返回 `401`；installation/target identity 错配返回 `400`；超过 payload 上限返回 `413`。
- 同一 delivery + 同 payload 幂等；同 delivery + 不同 payload 返回 `409` 并保留 replay conflict 审计；同 provider event 换 delivery ID 仍去重。审计 ledger 清理后 compact replay guard 仍拒绝旧 delivery。
- 旧 `occurred_at` 事件返回 `stale`，不覆盖较新对象，也不推进 projection revision；polling 的较旧响应同样不能回写较新的 Webhook fact。
- 同一 provider tuple 中 payload/visibility 冲突时，后到 Webhook 不会按到达顺序覆盖；对象保持原事实、标记 `source_conflict_pending`/stale、返回 `reconcile_required` 并请求权威 reconcile。visible→deleted、deleted→visible 和同秒 A/B 逆序均有真实 TLS/PostgreSQL 回归。
- 权威 poll/reconcile 可用同 tuple 快照消除冲突；非冲突的同 tuple poll 仍不能替换完整 Webhook fact、digest、revision 或 `fact_source`。
- 明确 `deleted` 事件推进 revision 并 tombstone；Webhook 缺失本身不删除对象。
- Comment/unsupported 事件先把相关对象标为 stale，或把 binding 标为 stale，再推进 revision 并请求 reconcile。对象尚未导入时 pending invalidation 会保留；`source_document_generation` 防止旧 Source Reader 响应覆盖新事实。
- Webhook 处理中或 claim 后到达的后续 reconcile 请求不会被当前同步 run finalization 清掉；下一轮立即到期，active lease 也不会吞掉显式 reconcile。
- `github_webhook_audit` 按 connection/provider identity/分钟记录 delivery、applied、duplicate、stale、reconcile-required、failed、最大延迟和事件滞后。
- Webhook 与 polling 共用 `github/fact.rs` canonical normalization；Issue/Discussion/PR/Review/Check 有同构回归。普通同 tuple poll 不会“富化”或改写 Webhook fact、digest、revision、`fact_source`；只有已标记冲突的权威 poll/reconcile 快照可以清 pending 并接管收敛结果。
- 非冲突的同 provider `external_updated_at + source_version` 下，poll 不得替换完整 fact、digest、revision 或 `fact_source`；仅 webhook 可补齐。同秒 webhook 后 poll 的更高/更低 digest 两方向均有真实 PostgreSQL 回归。
- Check Run 使用 `queued`、`in_progress:started_at`、`completed:completed_at` 的单调 source version，并有 queued→in_progress→completed 集成测试。
- Source Reader CAS 测试先读取 generation，再让真实 Webhook PostgreSQL 事务推进 generation；旧读取的 `store_source_document` 事务被拒绝，只有新 generation 事务成功清 dirty/fresh。锁屏障测试另用两个真实 PostgreSQL 事务验证 Webhook 与 sync finalize 按 `sync_state → binding → object` 串行且不死锁。
- Webhook 实际写入的 DB `payload_digest` 与独立 raw REST issue JSON fixture 的 `GitHubObjectData` digest 相等；REST fixture 不经过 Webhook envelope，也不只比较两个调用同一 normalizer 的 wrapper。

## 使用范围

本次未启用生产 Webhook，也未连接真实公网回调 endpoint。测试使用受控 GitHub payload、真实 TLS、真实 PostgreSQL 和现有 sync worker fixture。真实 GitHub App 的重投、公网 TLS 终结、代理行为和部署 secret 轮换仍属于部署环境验收，不在本次 fixture 中冒充为已完成。

PR 已 retarget 到 `main`，Windows workflow 随 `pull_request` 触发；最终结果按 rebase 后固定 head SHA 的完整 CI run 记录，未完成前不写成通过。
