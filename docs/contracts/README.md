---
slug: /contracts
title: Kshift 合同基线
type: reference
status: active
updated: "2026-12-25"
keywords:
  - 合同
  - protobuf
  - JSON Schema
  - Release
description: 列出 Kshift v0.1 的协议、Workspace 隔离、FFI 和 Release 合同入口。
---

# Kshift 合同基线

> 结论：`kshift.v1` 是 Rust client 和 server 的团队协作协议基线。Local-First Sync Contract 定义默认游客本地加密存储、可选登录和 `kshift.sync.v1` 云同步边界。Workspace Contract 定义 Project 之上的服务端隔离、默认空间和成员权限兼容边界。GitHub Integration Contract 定义外部身份、同步和写入兼容边界。Release JSON Schema 是 manifest 和 fragment 的结构基线。

## 1. 文件

| 合同 | 文件 | 用途 |
| --- | --- | --- |
| gRPC/protobuf | [kshift.proto](../../proto/kshift/v1/kshift.proto) | 命令、snapshot、事件和服务 |
| GitHub gRPC/protobuf | [github.proto](../../proto/kshift/v1/github.proto) | GitHub connection、import、projection、binding progress、freshness 和 Source Reader 服务 |
| Workflow protobuf | [workflow.proto](../../proto/kshift/v1/workflow.proto) | Discussion 交付状态机和审计类型；不新增 RPC |
| Delivery pipeline protobuf | [pipeline.proto](../../proto/kshift/v1/pipeline.proto) | 统一交付流水线的只读事实、规则、图隔离和裁决输出 |
| Buf 配置 | [buf.yaml](../../buf.yaml) | lint 和 breaking-change 配置 |
| Release manifest | [release-manifest.schema.json](../../schemas/release-manifest.schema.json) | 一次 Release 的事实源 |
| Release fragment | [release-fragment.schema.json](../../schemas/release-fragment.schema.json) | 单平台构建贡献 |
| Manifest 示例 | [release-manifest.example.json](../../schemas/examples/release-manifest.example.json) | Preview 结构示例 |
| Fragment 示例 | [release-fragment.example.json](../../schemas/examples/release-fragment.example.json) | Server 结构示例 |

## 2. Active Spec

| 领域 | 当前规则 |
| --- | --- |
| 领域语义 | [KS-DOMAIN](../specs/domain.md) |
| 本地优先与加密同步 | [KS-DOMAIN](../specs/domain.md)、[KS-ARCH](../specs/architecture.md)、[KS-INT](../specs/integration.md)、[KS-UI](../specs/ui.md) |
| 协议、同步和 FFI | [KS-ARCH](../specs/architecture.md) |
| GitHub 集成边界 | [KS-INT](../specs/integration.md) |
| 安全、容量和恢复 | [KS-OPS](../specs/operations.md) |
| Release 和质量门禁 | [KS-RELEASE](../specs/release.md) |

## 3. 合同文档

| 文档 | 内容 |
| --- | --- |
| [Protocol Contract](protocol-v0.1.md) | 传输、错误、幂等、快照、事件和 FFI 边界 |
| [Local-First Sync Contract](local-first-sync-v1.md) | 游客本地加密存储、登录会话、加密同步、离线 outbox、冲突、密钥轮换与设备撤销 |
| [Workspace Contract](workspace-v1.md) | Workspace 隔离、默认个人空间、团队角色、迁移、命令幂等和 v1 兼容扩展 |
| [GitHub Integration Contract](github-integration-v1.md) | 外部身份、仓库映射、权限、同步、写入和迁移边界 |
| [Workflow Contract](workflow-v1.md) | 模板、状态边、门禁、平台、Baseline 与写回身份 |
| [Unified Delivery Pipeline Contract](pipeline-v1.md) | 15 节点流水线、criteria-v1、结构化缺口、UI/MCP 同源读取和只读边界 |
| [Release Contract](release-v0.1.md) | 发布通道、manifest、Promotion 和回滚 |

## 4. 状态

合同状态为 `active`。合同结构已冻结。`OQ-011` 已在 R0 正式评审中关闭。

## 5. 变更规则

- `kshift.v1` 内只允许兼容变更。
- 删除字段时保留 field number 和 field name。
- 破坏性变更使用新的 package major version。
- JSON Schema 使用新增可选字段保持兼容。
- 删除或收紧字段时更新 schema version。
- 所有合同变更必须链接 Active Spec 和 Decision Issue。
- 所有示例必须通过自动校验。
