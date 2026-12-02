---
slug: /docs/reverse-coverage
title: Kshift 能力反向覆盖门禁
type: reference
status: active
updated: "2026-12-02"
keywords:
  - capability
  - reverse coverage
  - RPC
  - FFI
  - MCP
  - UI
related_issue: "https://github.com/wyz541/Kshift/issues/247"
description: 说明 domain command、RPC、Core、client、FFI、CLI、MCP、UI 和平台表面的反向覆盖规则。
---

# Kshift 能力反向覆盖门禁

> 结论：`capabilities/catalog.v1.json` 是业务能力 canonical manifest；`migration.v1.json` 是清零账本；本地工具和纯平台行为必须进入独立 manifest，不能伪装成业务 capability。

## 检查范围

| 表面 | 来源 | 规则 |
| --- | --- | --- |
| domain command | `crates/kshift-domain/src/lib.rs` | 每个变体必须绑定既有 capability，Plan 内部命令按 `reverse-coverage.v1.json` 折叠 |
| gRPC | `proto/**/*.proto` | 每个 RPC 和 oneof variant 必须被 catalog 覆盖 |
| Core API | `core_api.rs` / `core_watch_api.rs` / `core_github_api.rs` / `core_attachment_api.rs` | active/derived binding 必须对应真实方法 |
| client | `crates/kshift-client/src` | 每个 `pub async fn` 必须是业务 binding 或 local utility |
| FFI | `crates/kshift-ffi/src` | 每个 `#[no_mangle]` export 必须进入 catalog 或 adapter utility manifest |
| CLI | `crates/kshift-cli/src/dispatch.rs` | 每个 dispatch 必须等于 catalog id |
| MCP | `crates/kshift-mcp/src/protocol.rs`、`mcp_resource.rs` | 只读 tool/resource 必须有 capability；写工具必须 forbidden |
| UI | `capabilities/ui-map.v1.json`、`ui-exceptions.v1.json` | 业务调用必须 mapping；纯呈现/平台行为必须有未过期 exception |
| platform | `capabilities/platform-capabilities.v1.json` | 系统、偏好、future 和 not-applicable 表面必须有 owner、验证和复核日期 |

## 清零规则

- `known_gap` 必须为 `0`。
- migration ledger 必须覆盖每个 catalog capability，并至少记录一个 source。
- FFI/client local utility 使用 `capabilities/adapter-utilities.v1.json`；同一 symbol 不得同时是业务 binding。
- 仓库只保留一个 `kshift_ffi.h`：`include/kshift_ffi.h`。
- 新增未登记 RPC、command、client method、FFI export、MCP tool/resource 或 UI 业务调用时，门禁失败。

## 运行

```bash
python3 scripts/test_check_platform_capabilities.py -v
python3 scripts/check_platform_capabilities.py
python3 scripts/test_check_reverse_coverage.py
python3 scripts/check_reverse_coverage.py
```

完整 R0、workspace、PostgreSQL、CLI、UI 和跨适配器证据仍按工作流执行。
