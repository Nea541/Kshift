---
slug: /evidence/runtime-performance/scouts/client-ffi
title: Client/FFI/MCP/CLI performance scout — Issue #392
type: report
status: in_progress
updated: "2026-12-13"
keywords:
  - performance
  - client
  - ffi
  - mcp
  - cli
description: Read-only hotspot audit for Client, FFI, MCP and CLI runtime capabilities.
---

# Client/FFI/MCP/CLI performance scout — Issue #392

Read-only audit at `main@8a8bf12476909fed35b7673d9348ca85e820fe13`.

## Measured structural overheads

| Severity | Finding | Evidence |
| --- | --- | --- |
| Critical | CLI/MCP derived reads fetch complete snapshots for narrow projections | `crates/kshift-cli/src/dispatch.rs:188-269`, `crates/kshift-mcp/src/protocol.rs:235-294` |
| Critical | Snapshot cache serializes only to measure size, clones into cache and returns another copy | `crates/kshift-client/src/client.rs:315-330`, `crates/kshift-client/src/cache.rs:80-171,447-450` |
| Critical | FFI input/output crosses JSON buffers and Swift copies into `Data` again | `crates/kshift-ffi/src/buffer.rs:35-76`, `Sources/KshiftFFI/KshiftRustClient.swift:58-65` |
| Critical | MCP can serialize the same result 2-4 times for mirror, envelope and size checks | `crates/kshift-mcp/src/protocol.rs:78-129,392-415` |
| Critical | One-shot CLI builds a Tokio runtime/client/channel/TLS connection per call | `crates/kshift-cli/src/main.rs:4-8`, `crates/kshift-cli/src/runtime.rs:113-211,295-305` |
| High | Pipeline detail recomputes/serializes full result with no revision cache | `crates/kshift-server/src/workflow/pipeline.rs:3991-4004`, `crates/kshift-client/src/pipeline.rs:8-20` |
| High | FFI work-item load can make 10 sequential RPC pages | `crates/kshift-ffi/src/lib.rs:276-331` |
| High | MCP rebuilds all tool definitions on every `tools/list` | `crates/kshift-mcp/src/protocol.rs:179-188,374-390` |

## First implementation target

MCP adapter-only:
- cache immutable `tools/list` response/schema;
- serialize the final JSON-RPC envelope once;
- remove redundant `Value -> String -> Value` mirror path without changing the 16 MiB limit or error semantics.

Expected 100x is plausible only on warm adapter-only paths. Cold CLI and live network paths remain process/external-bound.

## Benchmark layers

- L0: Core projection / JSON encode-decode.
- L1: Rust client against mock TLS server.
- L2: FFI C ABI with pre-created handle.
- L3: Swift FFI adapter.
- L4: MCP `handle_line` with FakeBackend.
- L5: persistent MCP process vs one-request process.
- L6: in-process CLI dispatch vs one-shot CLI process.
- L7: opt-in PostgreSQL/TLS server.
