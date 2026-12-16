---
slug: /evidence/issue-394-workflow-sync-performance/workflow-fact-batch
title: Issue 394 workflow provider fact batch
type: evidence
status: review
updated: "2026-12-13"
keywords:
  - workflow
  - pipeline
  - provider facts
  - PostgreSQL
  - N+1
description: Records the W64 workflow provider-fact batching optimization and its measured PostgreSQL result.
---

# Issue 394 workflow provider fact batch

## Scope

This change replaces the per-reference workflow evidence read in
`WorkflowApi::attestations` with one bounded set-based provider-fact query.

The measured workload is the W64 fixture:

- 64 attestations in the active workflow attempt;
- 8 unique source-fact references per attestation;
- 512 provider objects and 512 expected fact reads;
- one active GitHub project binding;
- the same project/tenant and freshness rules as production.

## Result

Release-mode PostgreSQL benchmark on the local Apple Silicon macOS host:

| Metric | Legacy per-reference reads | Batched query | Improvement |
| --- | ---: | ---: | ---: |
| p50 | 68,613,125 ns (68.61 ms) | 17,091,375 ns (17.09 ms) | **4.01×** |
| p95 | 107,149,125 ns (107.15 ms) | 21,653,125 ns (21.65 ms) | **4.95×** |
| Provider fact SELECT statements | 512 | 1 | **512× fewer** |
| Attestation read SQL (including the attestation SELECT) | 513 | 2 | **256.5× fewer** |

Run shape: 5 warm-up samples, 30 measured samples, one release test process.
The complete raw output is in `workflow-fact-batch-benchmark.txt`.

Run-to-run p95 was sensitive to local PostgreSQL/OS scheduling. Across three
runs the observed p50 improvement was 3.90×–5.76× and the observed p95
improvement was 2.60×–13.71×. The statement reduction remained 512 → 1 in
every run. These are internal fact-read measurements, not a claim of an
end-to-end 100× capability improvement.

## Preserved semantics

- The caller's PostgreSQL transaction remains REPEATABLE READ/read-only or
  transaction-scoped as before.
- The batch query takes `FOR SHARE` locks on the exact object, binding and
  connection rows.
- Project authorization, active binding, enabled connection, visible object,
  non-truncated object and provider/binding freshness conditions are unchanged.
- Missing, hidden, truncated or mismatched facts still become `Unknown`,
  `Stale`, or `Failed` through the existing predicate path; they do not pass.
- Provider source version matching remains per reference, even when two
  references identify the same object.
- Duplicate fact references are deduplicated only for the SQL read; every
  attestation still evaluates every original reference and keeps its evidence
  identity.
- The exact workflow gate predicate and anchor metadata derivation are unchanged.

## Correctness tests

The W64 correctness test asserts that:

- all 64 attestations receive the expected `Passed` provider verdict;
- legacy and batched fact maps contain the same 512 facts;
- the legacy path executes 512 fact SELECTs and the batch path executes 1;
- the production `WorkflowApi::attestations` path completes on the same fixture.

Command:

```sh
TEST_DATABASE_URL='postgres://wyz@127.0.0.1:5432/postgres' \
  ./scripts/rust-toolchain.sh run cargo test -p kshift-server --lib \
  workflow::evidence::evidence_tests::w64_batch_preserves_provider_fact_verdicts \
  -- --exact --nocapture
```

## Benchmark command

```sh
TEST_DATABASE_URL='postgres://wyz@127.0.0.1:5432/postgres' \
KSHIFT_W64_PERF_SAMPLES=30 \
  ./scripts/rust-toolchain.sh run cargo test -p kshift-server --lib --release \
  workflow::evidence::evidence_tests::w64_workflow_fact_batch_benchmark \
  -- --ignored --exact --nocapture
```

## Actual checks

| Check | Result |
| --- | --- |
| `cargo test -p kshift-server --lib workflow::` | PASS — 33 passed, 1 benchmark ignored |
| W64 production-path correctness test | PASS — 1 passed |
| `workflow_cases::provider_gates_fail_closed_and_verified_path_reaches_archive` | PASS — 1 passed |
| `workflow_cases::revision_guards_dri_tiers_platforms_baseline_and_atomic_outbox` | PASS — 1 passed |
| `workflow_cases::tls_rust_client_and_ffi_share_one_committed_workflow` | PASS — 1 passed |
| `cargo fmt --all -- --check` | PASS |
| `cargo clippy -p kshift-server --all-targets -- -D warnings` | PASS |
| `./scripts/check-r0.sh` | PASS |

## Limitations

- The benchmark measures the provider-fact read path, not gRPC/TLS transport,
  PostgreSQL connection setup, roster loading or the complete workflow RPC.
- The fixture is synthetic and local; external GitHub RTT is excluded.
- No claim of an end-to-end 100× speedup is made here.
