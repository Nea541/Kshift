---
slug: /docs/r1-operations
title: Kshift R1 operations
type: reference
status: review
updated: "2026-11-13"
keywords:
  - PostgreSQL 18
  - TLS
  - migration
  - recovery
  - health check
description: 描述 Kshift R1 server 的角色、TLS、迁移、恢复和健康检查操作。
---

# Kshift R1 operations

## PostgreSQL roles

Use separate roles.

| Role | Permission |
| --- | --- |
| `kshift_owner` | owns schema and runs migrations |
| `kshift_app` | runtime DML only |
| `kshift_backup` | backup reads only |

Do not run the application as a superuser.

Example grants after migration:

```sql
GRANT USAGE ON SCHEMA kshift TO kshift_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA kshift TO kshift_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA kshift TO kshift_app;
ALTER DEFAULT PRIVILEGES FOR ROLE kshift_owner IN SCHEMA kshift
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO kshift_app;
ALTER DEFAULT PRIVILEGES FOR ROLE kshift_owner IN SCHEMA kshift
  GRANT USAGE, SELECT ON SEQUENCES TO kshift_app;
GRANT USAGE ON SCHEMA kshift TO kshift_backup;
GRANT SELECT ON ALL TABLES IN SCHEMA kshift TO kshift_backup;
```

Use `\password kshift_app` in `psql`. Do not put passwords in shell history,
source files, logs or Release assets.

## TLS

Set both paths.

```sh
export KSHIFT_TLS_CERT_PATH='/absolute/path/server.crt'
export KSHIFT_TLS_KEY_PATH='/absolute/path/server.key'
```

The certificate SAN must include the internal DNS name and loopback name used
by clients. Stable environments must not set `KSHIFT_ALLOW_INSECURE=true`.

## Migration

1. Create a `pg_dump --format=custom --no-owner --no-acl` backup.
2. Record PostgreSQL version, source commit, schema version and dump SHA-256.
3. Run `kshift-server migrate`.
4. Keep the printed migration digest.
5. Run `kshift-server check`.
6. Start or restart the server.

The server does not apply migrations at startup. It verifies PostgreSQL major
version 18, successful migration count, schema version and migration digest.
A mismatch stops startup.

## Recovery

Use the reviewed backup when a migration must be reversed.

1. Create an empty temporary database.
2. Run `pg_restore --no-owner --no-acl`.
3. Run `kshift-server check` against the restored database.
4. Run schema, foreign key and business invariant checks.
5. Switch the server DSN only after checks pass.
6. Keep the failed database until the incident review finishes.

Run `scripts/recovery-test.sh` for the repeatable rollback and restore drill.

## Health

Use the standard gRPC health service.

- Service name `""` reports overall readiness.
- Service name `kshift.v1.KshiftService` reports server readiness.
- A database ping failure changes both to `NOT_SERVING`.
- A recovery changes both back to `SERVING`.

Do not use reflection. Stable environments disable reflection.

## Shutdown

Send `SIGTERM` or `SIGINT`.

The server stops accepting new requests, waits for active requests, cancels
background tasks, closes the PostgreSQL pool and exits. Client streams close;
clients reconnect with jittered exponential backoff.

## Logs

Logs are JSON on stdout.

Sensitive values are forbidden in logs:

- bearer token
- database URL and password
- full command body
- attachment bytes

Log fields include request ID, user ID, project ID, client ID, command ID,
revision and command name.

## GitHub integration

GitHub polling is disabled by default. It starts only when
`KSHIFT_GITHUB_ENABLED=true` after connection and user-authorization records
exist. Controlled writes have a separate switch and remain disabled unless the
read path is configured. The optional GitHub webhook listener is disabled by
default, reuses the server TLS certificate, and requires a service-owned
`webhook_secret_ref` on each active connection.

| Environment variable | Default | Purpose |
| --- | ---: | --- |
| `KSHIFT_GITHUB_ENABLED` | `false` | Start the outbound GitHub synchronization worker |
| `KSHIFT_GITHUB_WRITE_ENABLED` | `false` | Start the leased controlled-write and unknown-reconciliation worker |
| `KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED` | `false` | Enable the signed GitHub webhook fact listener |
| `KSHIFT_GITHUB_WEBHOOK_BIND_ADDR` | `127.0.0.1:7444` | Webhook HTTP TLS bind address; must differ from the gRPC listener |
| `KSHIFT_GITHUB_WEBHOOK_MAX_PAYLOAD_BYTES` | `1048576` | Maximum accepted webhook body; 1 KiB to 25 MiB |
| `KSHIFT_GITHUB_POLL_INTERVAL_SECONDS` | `300` | Incremental polling cadence |
| `KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS` | `86400` | Full reconciliation cadence |
| `KSHIFT_GITHUB_FRESHNESS_BUDGET_SECONDS` | `600` | Fresh-to-stale budget |
| `KSHIFT_GITHUB_REQUEST_TIMEOUT_SECONDS` | `30` | Per-request timeout |
| `KSHIFT_GITHUB_PAGE_SIZE` | `50` | Provider page size, maximum 100 |
| `KSHIFT_GITHUB_MAX_PAGES_PER_RUN` | `100` | Bounded run budget |
| `KSHIFT_GITHUB_MAX_CONCURRENT_REQUESTS` | `4` | Global GitHub request concurrency |
| `KSHIFT_GITHUB_RETRY_MAX_ATTEMPTS` | `6` | Transient retry budget |
| `KSHIFT_GITHUB_SECRET_KEK_FILE` | unset | `0600` AES-256 KEK for `envelope:` user-token files |

GitHub App private keys and client secrets use `0600` service-owned `file:`
references. User access and refresh tokens use `envelope:` references and are
encrypted with AES-256-GCM using `KSHIFT_GITHUB_SECRET_KEK_FILE`; the database
stores only references. User authorization must be refreshed before access
expiry; expired authorization invalidates GitHub-derived reads until the user
reauthorizes. Enabling `KSHIFT_GITHUB_WRITE_ENABLED` or
`KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED` without `KSHIFT_GITHUB_ENABLED` is
rejected at startup.

The webhook route is `/webhooks/github/{connection_id}`. Provision the GitHub
App webhook secret through the connection's `webhook_secret_ref`; configure the
GitHub App to send at least Issues, Discussions, Pull requests, Pull request
reviews, Check runs and Pushes. Webhook facts use the same projection revision
as polling, while missed or unsupported deliveries are recovered by polling and
full reconciliation. See the [GitHub webhook runbook](runbooks/github-webhook.md).

## GitHub write operations

- Submission rechecks the Kshift project role and live user GitHub permission.
  The worker rechecks authorization, repository permission, projection
  revision and target source version immediately before sending.
- `(client_id, command_id)` is unique. Reusing it with a different actor,
  project, binding or normalized mutation digest returns a conflict.
- PR creation can only reference existing branches. There is no API for merge,
  object/repository deletion, branch creation/rewrite, force push, permissions
  or App setting writes.
- A `403` is a definite permission failure. A `429` or secondary rate limit is
  a definite retryable failure; the next attempt respects `Retry-After` and
  reset time. Timeout, 5xx and invalid success responses become `unknown`.
- Do not resend an `unknown` operation. Request reconciliation first. If the
  provider cannot confirm and the write is no longer needed, abandon it with an
  operator reason. The reason is stored only as a SHA-256 digest.
- Operation lease ownership fences stale workers. A second worker cannot claim
  the same operation while the lease is valid, and state transitions require
  the current lease owner.
- Audit records contain actor IDs, GitHub actor identity, mutation metadata,
  body SHA-256, provider result identity and sanitized error classes. They do
  not contain tokens, full bodies, raw webhooks or operation payload bytes.

## Retention

The cleanup task runs hourly.

- Outbox events expire after 7 days by default.
- Idempotency results expire after 7 days.
- GitHub projection events expire after 7 days.
- Processed GitHub delivery receipts and completed sync runs expire after 30 days.
- Disabled-binding source bodies and comments are removed after 30 days.
- GitHub operation events expire after 7 days. Terminal operation request
  payloads are cleared after 7 days; terminal attempts are removed after 30 days.
- A client with an older cursor receives `ResetRequired`.
