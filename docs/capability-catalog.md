---
slug: /capability-catalog
title: Kshift capability catalog
type: reference
status: active
updated: "2026-12-01"
keywords:
  - capability
  - CLI
  - MCP
  - FFI
  - Core API
description: 说明 Kshift capability catalog 的 canonical source、binding、门禁和迁移记录。
---

# Kshift capability catalog

> 结论：`capabilities/catalog.v1.json` 是跨适配器能力语义的 canonical manifest，也是版本化机器可读 snapshot。`kshift.v1` protobuf 继续是 wire schema authority。

## 文件

| 文件 | 作用 |
| --- | --- |
| [`catalog.v1.json`](../capabilities/catalog.v1.json) | capability id、Schema、effects、auth、errors、revision、recovery、exposure 和 bindings |
| [`capability-catalog.schema.json`](../schemas/capability-catalog.schema.json) | catalog 的 JSON Schema Draft 2019-09 |
| [`migration.v1.json`](../capabilities/migration.v1.json) | 现有能力迁移状态、下一步和复核日期 |
| [`ui-exceptions.v1.json`](../capabilities/ui-exceptions.v1.json) | 纯 UI 或平台系统例外登记格式 |
| [`fixtures/manifest.v1.json`](../capabilities/fixtures/manifest.v1.json) | adapter 与 canonical payload 的 golden fixture 清单 |

`kshift-contract` 通过 `capability_catalog()` 提供 typed loader。MCP 工具定义从 catalog 派生；CLI 按 catalog 做显式 typed dispatch。首版 CLI 开放 `project.list`、`project.overview`、`task.search`、`task.get` 和 `mindmap.get`，具体用法见 [CLI 文档](cli.md)。

## 门禁

```sh
python3 scripts/check_capability_catalog.py
python3 scripts/test_check_capability_catalog.py
scripts/test-cli-contract.sh
```

检查内容包括：

- capability id 唯一、排序稳定。
- 每个 capability 的必填字段完整。
- 写能力有 idempotency 和 confirmation 元数据。
- MCP 不暴露写能力。
- gRPC RPC 和 command variant 存在于 `buf build` descriptor set。
- Core API 和 FFI binding 指向实际方法、导出和 C header 符号。
- `adapter_schemas` 和 golden fixtures 覆盖与 canonical payload 不同的 adapter 载荷。
- MCP 工具名称存在于真实 dispatch match。
- active CLI exposure 的 `cli_dispatch` 存在于 `kshift-cli` typed dispatch。
- migration 引用的 capability 存在。
- UI-only 例外不承载业务状态，且有 owner、替代验收和复核日期。

## 修改规则

- 不重命名已发布的 capability id。
- 改变 effect、auth、confirmation、recovery 或公开 Schema 语义时，提升 catalog major 或新增 capability id。
- 破坏性 protobuf 变化仍必须新增 package major。
- 已知边界缺口使用 `known_gap`，记录 owner、原因和不超过 180 天的复核日期。
- 不新增内容重复的第二份 capability snapshot。
