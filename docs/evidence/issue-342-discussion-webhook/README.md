---
slug: /evidence/issue-342-discussion-webhook
title: Issue #342 Discussion repository webhook 身份归一化证据
type: evidence
status: active
updated: "2026-12-09"
owner: "@wyz541"
keywords:
  - GitHub
  - Discussion
  - webhook
  - PostgreSQL
description: 记录真实 Discussion repository webhook 的数字 id 与 node_id 归一化、webhook/polling digest 一致和 HMAC→PostgreSQL 回归证据。
---

# Issue #342 Discussion repository webhook 身份归一化证据

## Reproduction

The failed #334 live run at `build/acceptance-334/20261208T185659Z-55282`
captured a real repository-target `discussion.edited` delivery for
`wyz541/Kshift-288-sandbox`:

- `discussion.id = 11506774` (number)
- `discussion.node_id = D_kwDOWK5mHc4Ar5RW` (string)
- Kshift receiver response: HTTP 400
  `{"error":"required provider string identity is missing"}`

The raw discussion payload is preserved at
`fixtures/github/discussion-edited-repository-webhook.json` with SHA-256
`414e5f00462a862077274c2ac29fb411b98d377203d913573a93bb1972e065ad`.

## Canonical result

`fact::discussion_fact` now resolves identity in this order:

1. non-empty string `id`;
2. non-empty string `node_id`;
3. numeric `id` converted to its decimal string.

For the captured webhook, both repository webhook parsing and GraphQL polling
normalize to:

- kind: `discussion`
- `external_object_id`: `D_kwDOWK5mHc4Ar5RW`
- `source_url`: `https://github.com/wyz541/Kshift-288-sandbox/discussions/30`
- identical `GitHubObjectData` and serialized SHA-256 digest

`source_url` accepts GraphQL `url` first and repository webhook `html_url` as
the compatible fallback.

## Verification

| Check | Command | Result |
| --- | --- | --- |
| Webhook unit tests | `cargo test -p kshift-server github::webhook::tests --lib` | 7 passed, 0 failed |
| Discussion HTTP parser | `cargo test -p kshift-server --test github_http_transport discussion` | 1 passed, 0 failed |
| PostgreSQL 18 + TLS webhook integration | `TEST_DATABASE_URL=... cargo test -p kshift-server --test github_webhook_integration` | 8 passed, 0 failed |
| Workspace/all targets | `TEST_DATABASE_URL=... cargo test --workspace --all-targets` | 354 passed, 0 failed, 1 ignored |
| Formatting | `cargo fmt --all -- --check` | passed |
| Clippy | `cargo clippy --workspace --all-targets -- -D warnings` | passed |
| R0 | `./scripts/check-r0.sh` | passed |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | 69 capabilities, 47 RPCs |
| UI/platform boundaries | `./scripts/check-platform-boundaries.sh` | passed |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | 69 capabilities, 47 RPCs, 57 FFI symbols |
| Issue relation audit | `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 342` | 1 subject, 0 errors, 0 warnings |

The PostgreSQL/TLS regression sends the captured payload through the HMAC
receiver using repository target headers and asserts:

- HTTP 202 with `disposition = applied`;
- exactly one `discussion` external object;
- object ID `D_kwDOWK5mHc4Ar5RW`;
- the expected webhook `source_url` and canonical payload digest;
- a subsequent GraphQL-shaped polling update with the same fact does not add an
  object, change the digest, change `fact_source`, or advance the projection
  revision.

## Boundaries

- No Issue, Pull Request, or Review fact schema changed.
- No pipeline rule, contract, migration, or production project changed.
- This run used the isolated PostgreSQL/TLS harness; the full #334 sandbox live
  acceptance must be rerun on the merged main commit.
- Production webhooks and production project bindings remain disabled.
