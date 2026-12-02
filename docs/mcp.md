---
slug: /mcp
title: Kshift MCP Server
type: reference
status: active
updated: "2026-12-02"
keywords:
  - MCP
  - Agent
  - stdio
  - 只读
  - 项目
description: 说明 Kshift MCP Server 的只读 stdio 入口、配置环境变量、工具和资源边界。
---

# Kshift MCP Server

> 结论：`kshift-mcp` 是只读 stdio MCP adapter。它通过共享 `kshift-client` 读取 Kshift server，不直接访问 PostgreSQL，也不复制 Core API 业务规则。工具名称和输入 Schema 从 canonical capability catalog 派生；overview、task 和 mind-map 输出复用 `kshift-core` 的共享投影。

## 启动

```sh
export KSHIFT_ENDPOINT='https://kshift.internal:8443'
export KSHIFT_CA_PATH='/absolute/path/to/ca.pem'
export KSHIFT_TOKEN='agent-scoped-token'
cargo run -p kshift-mcp
```

可选变量：

| 变量 | 用途 |
| --- | --- |
| `KSHIFT_TLS_DOMAIN` | 覆盖 TLS server name |
| `KSHIFT_MCP_DEADLINE_SECS` | 单次读取 deadline，默认 10 秒 |

## 工具

工具元数据来自 [`capabilities/catalog.v1.json`](../capabilities/catalog.v1.json)。MCP resources 使用 `kshift-contract` 的显式 `McpResourceBinding` 元数据，不依赖只检查 tools 的路径。首版只读工具：

- `list_projects`
- `get_project_overview`
- `search_tasks`
- `get_task`
- `get_mind_map`

`get_mind_map` 使用任务父子关系和依赖关系生成只读导图投影。写入工具不注册；调用 `create_task`、`update_task` 等名称会返回 `read_only` 错误。CLI 与 MCP 的只读语义由 [`scripts/test-cli-contract.sh`](../scripts/test-cli-contract.sh) 对照验收。

## 资源

- `kshift://projects` → `project.list`
- `kshift://project/{project_id}/snapshot` → `project.overview`
- `kshift://project/{project_id}/mind-map` → `mindmap.get`

资源读取返回紧凑 JSON，不返回完整项目 snapshot。`fixed_mcp_resource()`、`template_mcp_resource()` 和 `mcp_resource_bindings()` 提供固定资源、模板资源及其 capability id，供 #247 的反向覆盖和 catalog 门禁使用。

Work List 的跨 Kshift task / GitHub object 查询由 `kshift-core::project_work_list` 提供；它是来自已授权 snapshot 与已授权 GitHub projection 的派生投影，不是新的 MCP 事实源。MCP 不直接访问 GitHub，也不注册写工具或写 resource。

## 安全边界

- 认证 token 由 `kshift-client` 发送，不写入日志。
- 项目授权由 server 执行；MCP 不信任 shell 传入的 actor 或 role。
- 工具结果有列表、搜索和节点上限。
- 不直连 PostgreSQL，不暴露原始堆栈，不注册写工具。
