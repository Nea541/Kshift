---
slug: /evidence/issue-599-local-first-sync-spec
title: Issue #599 — 游客本地优先与加密同步 Active Spec / 合同证据
type: evidence
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - 本地优先
  - AES-256-GCM
  - Keychain
  - 加密同步
  - Threat Model
description: 记录游客本地优先存储、可选登录、设备会话、加密云同步、冲突、密钥轮换与撤销的 Active Spec 和合同交付证据。
---

# Issue #599 — 游客本地优先与加密同步 Active Spec / 合同证据

## 结论

PASS（Spec-first 设计、合同与静态门禁通过；本 Issue 只交付规范与合同，不实现本地数据库、登录 UI、同步服务或迁移代码，因此生产运行/界面证据不适用。实现由 #600–#602 交付并由 #603 独立验收）。

## 决策摘要

- 游客模式默认离线可用：本地 personal Workspace 使用 SQLite 事务保存文档，敏感文档字段以 AES-256-GCM 逐条加密；key 只进入 Apple Keychain 或 Windows DPAPI / Credential Manager。
- 云同步显式 opt-in：未登录或未确认时保持 `local_only`；登录不自动上传，登出保留本地游客数据并清除云端 token / 内存密钥 / 账号缓存访问。
- 独立协议边界：个人同步使用 `kshift.sync.v1` + `KshiftSyncService`，不修改既有 `kshift.v1` 团队协议；云端 personal Workspace 与 `workspace_member` 仍保持 Owner-only。
- 加密与密钥：本地 AES-256-GCM + 设备 nonce prefix/持久化单调 counter；云端 vault data key 由 KMS KEK 以 AES-256-GCM 包装，按设备撤销/周期轮换 epoch；TLS 1.2+ AEAD、优先 1.3。
- 离线与冲突：SQLite 写入与 outbox 原子提交；服务端 per-entity cloud version CAS + HLC；无重叠字段确定性三路合并，重叠字段、Markdown、数组与 delete/update 竞争必须保留双方完整密文并进入 `conflict_pending`，禁止静默覆盖。
- 威胁边界：保护本地磁盘/平台备份、传输、云端数据库/对象存储和备份，防止未授权账号、跨 Workspace 与被撤销设备读取新 epoch 数据；本版不是恶意云管理员/KMS 管理员的端到端零知识方案，且设备撤销不能远程擦除旧设备已下载数据。

## 交付文件

- [Local-First Sync Contract v1](../../contracts/local-first-sync-v1.md)：加密参数、nonce/AAD、密钥层级与轮换、`kshift.sync.v1` RPC/消息、SQLite/PostgreSQL schema 计划、outbox、同步状态、冲突算法、迁移、威胁模型、capability/FFI/CLI/MCP 计划和验收入口。
- [KS-CORE](../../specs/core.md)：产品默认游客本地可用与显式登录同步范围。
- [KS-DOMAIN](../../specs/domain.md)：`FR-LFS-001` 至 `FR-LFS-012`，并收敛 `FR-DOC` / `FR-TB` / `FR-RM` 对个人本地权威的边界。
- [KS-ARCH](../../specs/architecture.md)：`ARC-LFS-001` 至 `ARC-LFS-013`、`CACHE` 与 `CTR` 合同兼容边界。
- [KS-INT](../../specs/integration.md)：`INT-LFS-001` 至 `INT-LFS-009` 登录、设备、同步鉴权与 adapter 边界。
- [KS-UI](../../specs/ui.md)：`UI-LFS-001` 至 `UI-LFS-012` 游客、登录确认、同步状态、冲突、设备撤销与无障碍交互。
- [KS-OPS](../../specs/operations.md)：`SEC-022` 至 `SEC-026`、`BKP-016` 本地/云端加密与威胁模型运行边界。
- [Protocol Contract](../../contracts/protocol-v0.1.md) / [Workspace Contract](../../contracts/workspace-v1.md) / [Contracts 基线](../../contracts/README.md)：兼容边界与 `kshift.sync.v1` 入口。

## 自动验证

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS — 8 Active Spec / 801 unique rules |
| Markdown / links / slugs | `python3 scripts/check_docs.py` | PASS — 302 Markdown / 18 JSON / 299 unique slugs |
| R0 全套 | `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs（本 Task 只定义后续登记计划，不提前篡改 catalog） |
| Platform / UI boundaries | `./scripts/check-platform-boundaries.sh` | PASS — `Platform boundary check passed` |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 599` | PASS — 0 error / 0 warning |
| Contract proto lint | 从合同提取 `kshift.sync.v1` proto 后 `buf lint` | PASS |
| Diff hygiene | `git diff --check` | PASS — 无输出 |

## 未覆盖与边界

- 未运行本地存储加密、Keychain/DPAPI、KMS、登录会话、同步服务和迁移代码测试：本 Issue 的实现明确排除这些代码，分别由 #600、#601、#602 交付，#603 统一验收。
- 未运行真实 App 截图或 AX audit：本 Issue 无用户界面实现；UI 证据将在 #602 / #603 提供。
- 未提前修改 `capabilities/catalog.v1.json` 或 protobuf 生成代码：合同规定 #600–#601 的 capability、binding 和迁移计划，避免规范 Task 与实现 Task 争抢生成物。

## Worktree 与交接

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-599-local-first-sync-contract`
- Branch：`issue/599-local-first-sync-contract`
- 下一步：#599 合并后解除 #600 阻塞；#600 完成后解除 #601，#601 完成后解除 #602，#603 进行独立 Acceptance。
