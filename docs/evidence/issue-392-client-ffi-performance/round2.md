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
description: Records canonical snapshot JSON reuse and zero-copy Swift buffer ownership after PR 397.
---

# Issue 392 snapshot cache and FFI buffer performance

## Result

Release-mode benchmark on Apple M1 Max, macOS 27.0.1, base `2ae3140dbfe3d6f1a489ac2b3db501572d90f6a8`.

Fixture: one deterministic project, 2,048 tasks, 128 members, **6,596,806 bytes** of canonical snapshot JSON. Each row has 30 samples with 64 measured calls per sample. The two paths were interleaved to reduce order bias. Exact output equality was asserted in-process.

| Exact measured path | Before p50 | After p50 | p50 speedup | Before p95 | After p95 | p95 speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Client cache: deep clone snapshot + serialize versus reuse canonical cached JSON | 4,578,661.45 ns | 21.48 ns | **213,115.88×** | 6,606,487.63 ns | 32.55 ns | **202,983.78×** |
| FFI-owned bytes: serialize versus cached JSON plus required owned-buffer copy | 4,578,661.45 ns | 170,283.20 ns | **26.89×** | 6,606,487.63 ns | 398,366.55 ns | **16.58×** |

The ≥100× result applies only to the client cache JSON-reuse adapter boundary. The FFI C buffer still needs one owned byte copy to preserve `KshiftBuffer` allocation and `kshift_buffer_free` compatibility. Full client/TLS/gRPC/FFI capability latency, process startup, and network time are not included.

## Audit after PR 397

- Warm MCP `tools/list` remains a valid adapter-only ≥100× result from #397; it is not a process or network result.
- The MCP 1 MiB result remains representation-bound because compatible output carries both escaped text mirror and `structuredContent` below the 4 MiB mirror cutoff. This change does not silently change that protocol shape.
- Before this change, `kshift_client_get_cached_snapshot` cloned the full `ProjectSnapshot` and serialized it on every call.
- Before this change, Swift copied the complete Rust JSON buffer into `Data` and then freed the Rust buffer.
- After this change, a cache entry retains the canonical JSON with the normalized snapshot; insert/event/command mutation refreshes both, while eviction, clear, authorization loss, and revision gaps discard both.
- Swift uses `Data(bytesNoCopy:)`; its deallocator calls `kshift_buffer_free`, so the large JSON is not copied a second time.

## Peak memory

`/usr/bin/time -l` reported **478,101,504 bytes** maximum RSS for the direct benchmark process. This is not a steady-state cache footprint: the before path intentionally allocates and releases 1,920 full snapshot clones/serializations, and macOS allocator retention dominates the peak. The retained canonical JSON for the fixture is 6,596,806 bytes. No production RSS improvement claim is made.

## Commands and results

| Check | Command | Result |
| --- | --- | --- |
| Canonical JSON correctness and invalidation | `cargo test -p kshift-client cache::tests --no-fail-fast` | PASS: 4 passed, 1 benchmark ignored |
| TLS snapshot JSON equality | `cargo test -p kshift-client --test tls_client tls_snapshot_and_retry_work` | PASS: 1/1 |
| FFI Rust boundary | `cargo test -p kshift-ffi --lib --no-fail-fast` | PASS: 16/16 |
| Swift buffer ownership | `KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter KshiftFFITests` | PASS: 3/3 |
| Full workspace | `cargo test --locked --workspace --all-targets --no-fail-fast` | PASS: no failures; benchmark-only test ignored |
| Formatting / strict Clippy | `cargo fmt --all -- --check`; `cargo clippy --locked --workspace --all-targets -- -D warnings` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| R0 / reverse coverage | `./scripts/check-r0.sh` | PASS; catalog 69/47, reverse 47 client methods / 57 FFI symbols / 21 utilities |
| Release benchmark | `./scripts/rust-toolchain.sh run env KSHIFT_SNAPSHOT_BENCH_TASKS=2048 KSHIFT_SNAPSHOT_BENCH_ITERS=64 cargo test -q -p kshift-client --release cached_snapshot_json_benchmark -- --ignored --nocapture` | PASS: 30 samples, exact output equal |

## Scope boundaries

- No authorization, cache key, revision-gap, eviction, 16 MiB output, error mapping, or C ABI layout changed.
- `KshiftBuffer` still carries a Rust-owned allocation released through `kshift_buffer_free`.
- The cache now retains canonical JSON in addition to the normalized snapshot; existing project-count and JSON-byte budgets remain unchanged.
- No capability-level 100× status is claimed for `project.snapshot`.
