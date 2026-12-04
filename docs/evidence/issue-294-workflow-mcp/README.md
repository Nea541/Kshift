---
slug: /evidence/issue-294-workflow-mcp
title: "Workflow MCP evidence for Issue #294"
type: reference
status: active
updated: "2026-12-05"
keywords:
  - Workflow
  - MCP
  - Evidence
description: Records local verification of the workflow read and preview tools and their execution boundary.
---

# Workflow MCP evidence for Issue #294

- Issue and decision: [Task #294](https://github.com/wyz541/Kshift/issues/294), [Discussion #288](https://github.com/wyz541/Kshift/discussions/288).
- Worktree: `/Users/wyz/repo/_worktrees/Kshift/issue-294-mcp-workflow-control`; branch: `issue/294-mcp-workflow-control`; clean starting point: `237c632` (includes #291 and #292).
- Tool inputs and examples: [MCP reference](../../mcp.md#工作流工具294). Only the four workflow reads are MCP-active. No UI mapping changed.

## Observed local checks

| Command | Result |
| --- | --- |
| `cargo test --locked --offline -p kshift-mcp` | 10 passed, including the stdio binary → shared client → loopback WorkflowService TLS integration. |
| `cargo test --locked --offline -p kshift-contract -p kshift-client -p kshift-ffi` | 68 passed: 40 contract, 12 client, 16 FFI. |
| `cargo test --locked --offline -p kshift-server --lib --test github_write_integration --test github_sync_integration` | 31 passed against temporary local PostgreSQL and mock provider fixtures; includes the existing execute/replay, receipt atomicity, and unknown writeback reconciliation regressions. |
| `cargo fmt --all -- --check`; `cargo clippy --locked --offline -p kshift-mcp -p kshift-contract -p kshift-client -p kshift-ffi --all-targets -- -D warnings` | Passed. |
| `python3 scripts/check_capability_catalog.py`; `python3 scripts/check_reverse_coverage.py`; `./scripts/check-r0.sh` | Passed. Optional Mermaid parsing was skipped (`MERMAID_EXTRACTOR` unset). The initial sandboxed R0 run could not bind its HTTP fixture; the permitted rerun passed. |

The stdio fixture verifies the typed bearer-authenticated calls and checks returned current node, inherited platforms, locked stages, event-scoped unknown writeback, stale gate evidence, rollback effects and GUI-only confirmation metadata. It verifies that revision conflicts, role denial, illegal transitions, project permission errors and missing events are distinguishable. It also proves that unconfirmed, caller-confirmed and high-risk requests cannot reach any WorkflowService write RPC. The golden fixtures are compared to actual `structuredContent`, not to a second local evaluation of the workflow.

## Not exercised by MCP

- MCP execute/replay, repository binding, evidence attestation and GitHub mutation/reconciliation are not implemented. [KS-ARCH](../../specs/architecture.md) `ARC-016` and `CAPC-007` forbid this submission path. #291 has no trusted human confirmation token or approval channel for MCP. Server/FFI regression coverage does not satisfy the MCP execution acceptance criterion.
- No live GitHub credentials, provider writes, repository import through MCP, or GUI handoff were tested. Preview does not claim that a later submit will pass, and a repeated preview is not replay of a committed transition.
- No PR, push or Issue closure was performed. No UI change requires Before/After screenshots.
