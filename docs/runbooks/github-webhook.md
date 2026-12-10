---
slug: /runbooks/github-webhook
title: GitHub Webhook 事实接入运维手册
type: reference
status: active
updated: "2026-12-08"
keywords:
  - GitHub
  - webhook
  - facts
  - reconciliation
  - security
description: 配置、验证、观测和回滚签名 GitHub Webhook 事实入口，以 polling 和 reconcile 兜底。
---

# GitHub Webhook 事实接入运维手册

## 结论

GitHub Webhook 是低延迟事实入口，不是执行器。Kshift 只验证 GitHub 签名、保存有界事实与投影 revision；GitHub 仍是事实权威，Agent 与外部工具仍保留全部写入权。Webhook 丢失、乱序或不可用时，polling 与完整 reconcile 必须恢复并最终收敛。

## 启用前检查

1. 保持 `KSHIFT_GITHUB_ENABLED=true`，并先完成 GitHub connection、installation 和仓库导入。
2. 为每个 connection 配置 `webhook_secret_ref`。secret 使用服务端 `file:` 引用且文件权限为 `0600`，不得写入数据库、Issue、PR、日志或客户端。
3. 配置 `KSHIFT_TLS_CERT_PATH` / `KSHIFT_TLS_KEY_PATH`。Webhook listener 复用该 TLS 证书。仅显式 `KSHIFT_ALLOW_INSECURE=true` 且 gRPC 与 webhook 都绑定 loopback 时允许本地明文；其他非 TLS 配置拒绝启动。
4. 设置独立的 `KSHIFT_GITHUB_WEBHOOK_BIND_ADDR`，默认 `127.0.0.1:7444`，不得与 gRPC 监听地址相同。
5. 设置 `KSHIFT_GITHUB_WEBHOOK_MAX_PAYLOAD_BYTES`，默认 `1048576`，范围 `1024..26214400`。
6. 仅在这些条件完成后设置 `KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED=true`。

## GitHub App 配置

- Webhook URL：`https://<kshift-host>/webhooks/github/<connection-uuid>`
- Content type：`application/json`
- Secret：与 connection 的 `webhook_secret_ref` 内容完全一致
- 最小事件集：Issues、Discussions、Pull requests、Pull request reviews、Check runs、Pushes
- App permissions 不增加任何 repository write scope

## 请求准入

Kshift 只有在以下条件全部满足时处理 fact：

- connection 存在且状态为 `active`；
- `X-Hub-Signature-256` 与 body 的 HMAC-SHA256 匹配；
- `X-GitHub-Delivery`、`X-GitHub-Event`、target type/id 和 `Content-Type` 合法；
- payload installation 与已配置 installation 一致；
- body 未超过配置上限；
- repository identity 能解析到 active binding。

原始 webhook body 不持久化。delivery ledger 只保存 identity、digest、时间、disposition、错误类别和 projection revision，并保留 365 天供审计。独立的 compact replay guard 在审计行清理后继续保留 `(connection_id, delivery_id)` 与 payload digest，不自动清理；因此旧 delivery 仍不能重放，冲突尝试也有长期计数。secret 轮换仍是捕获包泄漏后的必要处置。

## 幂等与顺序

- 第一幂等键是 `(connection_id, delivery_id)`。
- 第二幂等键由 event/action、repository、object identity、provider version、`occurred_at` 和 payload digest 生成。
- 相同 delivery 或相同 provider event 重投返回 `duplicate`，不增加 projection revision。
- provider version 或 `occurred_at` 更旧的事件返回 `stale`，不得覆盖较新事实。
- 同一 provider tuple 中 payload 或 visibility 冲突时不按到达顺序覆盖；返回 `reconcile_required`，保持旧事实并标记 `source_conflict_pending`/stale，等待权威巡检收敛。visible→deleted 与 deleted→visible 使用同一规则。
- 同一 delivery ID 携带不同 payload digest 返回 `409 replay_conflict` 并写失败审计。
- 明确 `deleted` 事件可以 tombstone；Webhook 未到达不能作为删除证据。

## 巡检兜底

以下情况登记 receipt 并请求巡检：

- comment、label、milestone、status、merge group、未知事件或无法完整归一化的事件；
- provider payload 缺少安全生成完整 fact 所需的字段；
- 事件影响源码正文、comment 或依赖关系，需要回源确认。comment 事件会把对应对象标记为 `source_document_dirty=true` 和 `stale`；Source Reader 成功缓存正文后才清除 dirty 并恢复 fresh。

巡检成功后沿用现有 `github_sync_run`、sync cursor、freshness 和 tombstone 规则。完整 reconcile 未耗尽所有 stream 时不得确认删除，也不得标记绑定为 fresh。

## 可观测性

```sql
SELECT connection_id, batch_start, deliveries, applied, duplicates, stale,
       reconcile_required, ignored, failed, max_latency_ms,
       max_event_lag_ms, degradation_reason, latest_projection_revision
FROM kshift.github_webhook_audit
ORDER BY batch_start DESC
LIMIT 60;
```

关键日志字段：`connection_id`、`delivery_id`、`event_name`、`disposition`、`latency_ms`、`projection_revision`、`reconcile_requested`。日志不得包含 signature、secret 或 raw payload。

## 故障处置

- `401`：核对 GitHub App 与 connection 的 secret，不要关闭验签。
- `404`：检查 connection UUID、active binding 和仓库身份。
- `409`：保留 delivery 审计，检查代理或重放来源；不要绕过 delivery ledger。
- `413`：先检查 GitHub 事件 payload 和代理配置；确需提高上限时重新评审并保持有界。
- `503`：检查 secret reference、connection 状态和 PostgreSQL；保持 binding `stale`/`unknown`，不能用缓存冒充 fresh。
- 批量 stale/duplicate 突增：检查 Webhook 重投风暴和 provider version；不要手工推进 revision。

## 回滚

设置 `KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED=false` 并重启服务可停止入站 Webhook。保留 delivery ledger、projection event、sync run 和 tombstone；继续 polling/reconcile。回滚不得删除 GitHub 事实、恢复已撤销 secret 或把旧 projection 标为 fresh。
