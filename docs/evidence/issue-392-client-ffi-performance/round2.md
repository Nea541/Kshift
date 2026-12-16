---
slug: /evidence/issue-392-client-ffi-performance/round2
title: Issue 392 snapshot cache and FFI buffer performance
type: report
status: active
updated: "2026-12-13"
keywords:
  - performance
  - snapshot cache
  - FFI
  - Swift
  - JSON
  - benchmark
description: Records canonical snapshot JSON reuse, strict cache accounting and zero-copy Swift buffer ownership after PR 397.
---

# Issue 392 snapshot cache and FFI buffer performance

## Result

Release-mode benchmark on Apple M1 Max, macOS 27.0.1, base `057c49efa994d03fb3a16579b70d9aa3c0c07dd0`.

Fixture: one deterministic project, 2,048 tasks, 128 members, **6,596,806 bytes** of canonical snapshot JSON. Each row has 30 samples with 64 measured calls per sample. Paths were interleaved to reduce order bias. Exact output equality was asserted in-process.

| Exact measured path | Before p50 | After p50 | p50 speedup | Before p95 | After p95 | p95 speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Client cache: deep clone snapshot + serialize versus reuse canonical cached JSON | 4,437,438.81 ns | 14.33 ns | **309,701.29×** | 4,655,384.77 ns | 29.30 ns | **158,903.80×** |
| FFI-owned bytes: serialize versus cached JSON plus required owned-buffer copy | 4,437,438.81 ns | 157,873.70 ns | **28.11×** | 4,655,384.77 ns | 184,227.88 ns | **25.27×** |

The ≥100× result applies only to the client cache JSON-reuse adapter boundary. The FFI C buffer still needs one owned byte copy to preserve `KshiftBuffer` allocation and `kshift_buffer_free` compatibility. Full client/TLS/gRPC/FFI capability latency, process startup, and network time are not included.

## Memory accounting

The reviewed version originally charged only the canonical JSON length while retaining both representations. That undercounted cache memory.

- `CacheEntry` retains `Arc<ProjectSnapshot>` plus canonical `Arc<[u8]>`.
- `estimated_retained_bytes(json_len)` charges both representations as `2 * json_len`.
- `put`, event application and command-result refresh all use the combined estimate.
- For the benchmark fixture, canonical JSON is 6,596,806 bytes and `CacheStats.bytes` is 13,193,612 bytes.
- `budget_counts_normalized_snapshot_and_canonical_json` proves a cache of `2 * json_len - 1` rejects the entry and exactly `2 * json_len` accepts it.

This preserves the previous estimate-based 128 MiB intent instead of silently allowing the JSON copy to live outside the budget. It intentionally reduces the maximum canonical JSON per cached project to roughly 64 MiB.

## Audit after PR 397

- Warm MCP `tools/list` remains a valid adapter-only ≥100× result from #397; it is not a process or network result.
- The MCP 1 MiB result remains representation-bound because compatible output carries both escaped text mirror and `structuredContent` below the 4 MiB mirror cutoff. This change does not silently change that protocol shape.
- `write_bounded_json` now validates and moves its already-serialized `Vec<u8>` into `KshiftBuffer`; it does not call `write_bounded_bytes`, so no extra `to_vec()` was added to generic FFI results.
- Only the Arc-backed cached snapshot path uses `write_bounded_bytes`, where one owned C-buffer copy is required.
- Swift uses `Data(bytesNoCopy:)`; its deallocator calls `kshift_buffer_free`, so the large JSON is not copied a second time in the host.

## Peak memory

`/usr/bin/time -l` reported **478,117,888 bytes** maximum RSS for the direct benchmark process. This is not a steady-state cache footprint: the before path intentionally allocates and releases 1,920 full snapshot clones/serializations, and macOS allocator retention dominates the peak. No production RSS improvement claim is made.

## Commands and results

| Check | Command | Result |
| --- | --- | --- |
| Canonical JSON, invalidation and combined budget | `cargo test -p kshift-client cache::tests --no-fail-fast` | PASS: 5 passed, 1 benchmark ignored |
| TLS snapshot JSON equality | `cargo test -p kshift-client --test tls_client tls_snapshot_and_retry_work` | PASS: 1/1 |
| FFI Rust boundary | `cargo test -p kshift-ffi --lib --no-fail-fast` | PASS: 16/16 |
| Swift buffer ownership | `KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter KshiftFFITests` | PASS: 3/3 |
| Full workspace | `cargo test --locked --workspace --all-targets --no-fail-fast` | PASS: no failures; benchmark-only test ignored |
| Formatting / strict Clippy | `cargo fmt --all -- --check`; `cargo clippy --locked --workspace --all-targets -- -D warnings` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| R0 / reverse coverage | `./scripts/check-r0.sh` | PASS; catalog 69/48, reverse 48 client methods / 57 FFI symbols / 21 utilities |
| Release benchmark | `KSHIFT_SNAPSHOT_BENCH_TASKS=2048 KSHIFT_SNAPSHOT_BENCH_ITERS=64 cargo test -q -p kshift-client --release cached_snapshot_json_benchmark -- --ignored --nocapture` | PASS: 30 samples, exact output equal |

## Scope boundaries

- No authorization, cache key, revision-gap, eviction, 16 MiB output, error mapping, or C ABI layout changed.
- `KshiftBuffer` still carries a Rust-owned allocation released through `kshift_buffer_free`.
- The combined cache accounting changes how much canonical JSON fits under a byte budget; it does not change the configured 128 MiB default or project-count limit.
- No capability-level 100× status is claimed for `project.snapshot`.
