---
slug: /evidence/issue-392-client-ffi-performance
title: Issue 392 MCP adapter performance evidence
type: report
status: active
updated: "2026-12-13"
keywords:
  - performance
  - MCP
  - tools list
  - JSON-RPC
  - 100x
description: Records the first measured MCP adapter optimization for Issue 392.
---

# Issue 392 MCP adapter performance evidence

## Result

Release-mode, in-process MCP adapter benchmark at commit `5e36c41319d4ee1704ed8b7696b89517ebd53c45`:

| Workload | Before | After | Speedup |
| --- | ---: | ---: | ---: |
| Warm `tools/list` | 138,104.66 ns/call | 596.16 ns/call | **231.66×** |
| 1 MiB tool result JSON-RPC line | 2,092,609.59 ns/call | 956,922.92 ns/call | **2.19×** |

The benchmark asserts exact byte equality between legacy and optimized JSON-RPC output for both workloads.

## Changes

- Immutable process-wide cache for the serialized `tools/list` result.
- Direct insertion of cached bytes into the JSON-RPC response.
- One serialization of `structuredContent`, then direct construction of the text mirror and result envelope.
- Direct success/error JSON-RPC encoding without an intermediate response `Value`.
- Preserved 4 MiB text-mirror cutoff and 16 MiB MCP tool-result limit.

## Scope boundary

- This proves an adapter-only warm-path 100× result for `tools/list`.
- The 1 MiB result remains representation-bound at 2.19× because sub-4 MiB responses intentionally contain the JSON twice: escaped text mirror plus `structuredContent`.
- Numbers exclude process startup, stdio transport and backend latency.

## Checks

- `cargo test -p kshift-mcp`: 13 passed, 1 benchmark ignored.
- Release benchmark: PASS.
- `bash scripts/test-cli-contract.sh`: PASS.
- `./scripts/check-r0.sh`: PASS.
- `cargo fmt --all -- --check`: PASS.
- `cargo clippy -p kshift-mcp --all-targets -- -D warnings`: PASS.

## Commands

```bash
KSHIFT_MCP_PERF_LIST_ITERS=5000 \
KSHIFT_MCP_PERF_PAYLOAD_ITERS=200 \
./scripts/rust-toolchain.sh run cargo test -q -p kshift-mcp --release \
  warm_path_benchmark -- --ignored --nocapture
```
