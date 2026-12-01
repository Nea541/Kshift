---
slug: /contracts/release-v0.1
title: Kshift Release Contract v0.1
type: reference
status: active
version: "0.1"
updated: "2026-12-01"
keywords:
  - GitHub Release
  - manifest
  - fragment
  - provenance
  - rollback
description: 定义 Kshift Release manifest、fragment、通道、门禁和回滚合同。
---

# Kshift Release Contract v0.1

> 结论：一次 Release 只有一个 manifest 和一个 GitHub Release。所有平台 fragment 必须来自同一 source commit。Draft 验证通过后只提升同一个 Draft。当前规则见 [KS-RELEASE](../specs/release.md)。

## 1. 合同文件

| 项目 | 文件 |
| --- | --- |
| Manifest schema | [`release-manifest.schema.json`](../../schemas/release-manifest.schema.json) |
| Fragment schema | [`release-fragment.schema.json`](../../schemas/release-fragment.schema.json) |
| Manifest 示例 | [`release-manifest.example.json`](../../schemas/examples/release-manifest.example.json) |
| Fragment 示例 | [`release-fragment.example.json`](../../schemas/examples/release-fragment.example.json) |

Schema version 为 `1`。

## 2. 通道

| 通道 | 版本格式 | GitHub Release | Stable 资产 |
| --- | --- | --- | --- |
| Preview | `0.x.y-preview.n` | Prerelease | 不适用 |
| Stable | `x.y.z` | 正式 Release | 必须符合 policy 允许的签名状态 |
| `hotfix`（仅 schema 兼容值） | `x.y.z` | 不发布 | 不适用 |

- `REL-C-001`：版本使用 SemVer 核心。
- `REL-C-002`：标签必须为 `v<version>`。
- `REL-C-003`：Preview 标签必须包含 `-preview.<n>`。
- `REL-C-004`：Stable 禁止 debug 或 unsigned application 资产。macOS Stable 允许 `ad-hoc` 签名；Developer ID 和 notarization 可选。
- `REL-C-005`：现行通道与修复路径见 [KS-RELEASE §5](../specs/release.md#5-通道和回滚)。发布工作流必须比对输入与 Draft manifest 的 `tag`、`channel`。
- `REL-C-006`：schema v1 的 `release/policy.json` 同时给出 Stable 必需平台及资产平台白名单，当前为 server、macOS、source。`decision_status` 仅指该签名和分发政策，不是 Promote 批准；历史 `decision_deadline` 是元数据，不是有效性门禁。iOS 内部测试与 Windows Preview 资产不得写入 Stable manifest。

## 3. Manifest

Manifest 是 Release 的唯一事实源。

| 字段组 | 必填内容 |
| --- | --- |
| Product | 产品名、version、channel、tag 和 source commit |
| OS | macOS 和 iOS 最低系统版本 |
| Database | PostgreSQL 18、exact version、schema version 和 migration digest |
| Assets | 文件名、平台、架构、角色、大小、SHA-256 和签名状态 |
| Signing | 签名状态、身份摘要和 notarization |
| Provenance | workflow、run ID、run attempt 和 artifact ID |
| Gates | gate 名称、结果和证据 |
| Limitations | 已知限制和非目标 |
| Rollback | 策略和说明 |
| Status | `draft`、`promoted` 或 `failed` |

Manifest 禁止包含以下内容。

- 密码、token、私钥或证书内容。
- 本机绝对路径。
- 未脱敏的用户数据。
- 未验证的 gate 结果。
- 同一文件名的重复资产。

## 4. Fragment

每个平台只上传一个 fragment artifact。

| 字段 | 规则 |
| --- | --- |
| `source_commit` | 必须与 manifest 一致 |
| `platform` | `macos`、`ios`、`server` 或 `source` |
| `architecture` | 必须与资产一致 |
| `assets` | 至少一个资产 |
| `signing` | 必须写出实际状态 |
| `provenance` | 必须对应真实 workflow run |
| `gates` | 至少一个 gate |
| `limitations` | 可以写空数组 |

文件名必须匹配 `^[A-Za-z0-9][A-Za-z0-9._-]*$`。禁止路径分隔符和控制字符。

### 4.1 Runtime evidence

Stable server 和 macOS fragment 必须引用对应平台的 runtime evidence 资产。

| 文件 | 平台 | 必需 gate |
| --- | --- | --- |
| `release/evidence/server-runtime.json` | `server` | `health`、`migration`、`backup-restore`、`startup-recovery`、`logs` |
| `release/evidence/macos-runtime.json` | `macos` | `install`、`upgrade`、`uninstall`、`rollback`、`liquid-glass`、`accessibility`、`performance` |

runtime evidence 使用 schema version `1`，至少包含以下内容。

| 字段 | 规则 |
| --- | --- |
| `source.commit` | 生成证据时的 clean source commit，必须位于候选 commit 的历史中 |
| `source.input_algorithm` | 固定为 `kshift-runtime-inputs-v1` |
| `source.input_scope` | 必须为 `server` 或 `macos`，只覆盖该平台制品实际依赖的输入 |
| `source.input_sha256` | 必须与候选 checkout 的运行时输入摘要一致 |
| `artifact` | Server 二进制摘要，或 macOS bundle ID、版本、签名和 executable 摘要 |
| `host` | macOS、arm64、系统版本；server 还包含 PostgreSQL 18 信息 |
| `gates` | 每个必需 gate 的 `passed` 状态和结构化观测 |
| `limitations` | 目标 host 和未覆盖范围 |

平台 workflow 使用 `release/tools/runtime-evidence.mjs verify` 校验 evidence。预览通道允许把这些 gate 标为 `skipped`；Stable 和 Hotfix 必须全部 `passed`。

校验支持两种模式：

- `exact`：用于证据生成 host，要求 evidence 中的 server/application SHA-256 与实际制品完全一致。
- `portable`：用于 CI 重建制品，要求平台源码输入摘要、版本、BUILD_INFO 或 macOS bundle 版本与签名身份一致；每个 CI 制品的具体 SHA-256 由 fragment 独立记录。

portable 模式不会把跨编译 host 的二进制 hash 差异当成源码不匹配。平台源码输入摘要仍是 runtime evidence 的主绑定。

Stable signing policy 只适用于可分发资产角色 `application`、`server-bundle` 和 `source`。`evidence`、manifest、checksums、SBOM 和 notes 使用 `not-applicable`，不得让元数据资产的签名状态伪装成应用签名。

## 5. 校验顺序

Release orchestrator 按以下顺序校验。

1. 解析 manifest 和 fragment。
2. 校验 JSON Schema。
3. 校验所有 source commit 相同。
4. 校验 version、channel 和 tag 相同。
5. 校验平台资产是否完整。
6. 校验文件名、大小和 SHA-256。
7. 校验签名状态和 Stable policy；notarization 仅在 policy 要求时校验。
8. 校验 gate 结果，并确认 Stable fragment 引用平台 runtime evidence 资产。
9. 校验 SBOM 和 provenance。
10. 校验 manifest 没有秘密和本机路径。
11. 创建 Draft。
12. 下载远端资产并重新计算 SHA-256。
13. 完成安装和升级验证。
14. Promote 同一个 Draft。

任一步失败时，Draft 不得 Promote。

## 6. Stable 门禁

Stable manifest 必须满足以下条件。

- [ ] 所有必需平台存在。
- [ ] 所有平台使用同一 source commit。
- [ ] 所有资产 digest 唯一且有效。
- [ ] macOS 签名和分发策略已批准；`ad-hoc` 或 Developer ID 签名均按当前 policy 接受，notarization 不是必需项。
- [ ] iOS 未出现在 Stable required platforms；内部测试证据若存在，明确标记 `NOT STABLE` 且不进入 manifest。
- [ ] macOS 安装、升级、卸载和回滚证据存在。
- [ ] Server 健康检查、启动恢复和日志检查通过。
- [ ] PostgreSQL 18 版本在支持范围内。
- [ ] Migration 从上一发布版本成功执行。
- [ ] 多人并发和 revision gap 测试通过。
- [ ] 2 倍目标负载测试通过。
- [ ] 备份和恢复演练通过。
- [ ] Liquid Glass 和无障碍门禁通过。
- [ ] SBOM、provenance 和 attestation 可验证。
- [ ] Release notes 包含最低系统、数据库、安装和限制。
- [ ] Release manager 已批准。

## 7. Draft 与 Promote

- Draft 在门禁完成前不可发布。
- Promote 只发布已验证 Draft。
- 按 [KS-RELEASE `REL-005`](../specs/release.md#4-单一写入者和-promote) 固定和复验完整附件清单；这个工作流 artifact 不属于 Release 附件，不改变 manifest schema。
- Promote 不重建资产。
- Draft 失败时删除 Draft。
- 失败 Draft 的资产不得直接发布。
- 部分成功不能进入 Stable。
- Stable 发布后禁止移动标签。
- Stable 发布后禁止覆盖同名资产。
- Stable 修复使用新 patch Release。
- Preview 修复使用下一个 preview 编号。

## 8. 更新

- Update feed 只读取 Stable Release。
- Update checker 只接受 GitHub Release URL；默认 feed 指向 [KS-RELEASE 指定的发布仓库](../specs/release.md#4-单一写入者和-promote)。
- 下载后必须校验 byte count 和 SHA-256。
- 安装前必须校验 code signature 和最低系统版本；Developer ID 与 notarization 不作为通用必需项。
- Schema migration 默认只向前。
- 已发布 Stable 的回滚使用新 patch Release。
- 不能原地更新的平台打开 Release 页面。

## 9. Release 证据

每个 Release 必须保留以下证据。

- Draft 和 Promote 的 workflow run ID。
- Manifest、fragment、checksums、SBOM 和 attestation。
- 平台构建日志和 gate 结果。
- Server 和 macOS runtime evidence，包括输入摘要、制品摘要和逐 gate 观测。
- macOS 安装、升级、卸载和回滚记录。
- iOS 内部测试构建和模拟器记录（仅保留为非 Stable 证据；没有时写明原因）。
- Server 启动、健康、日志和恢复记录。
- PostgreSQL 版本、schema 和 migration digest。
- 备份和恢复演练记录。
- 并发、revision gap 和 2 倍负载结果。
- UI 复用、Liquid Glass、无障碍和性能记录。
- [KS-RELEASE 所要求的 Promote environment 审批记录](../specs/release.md#6-release-证据)。

## 10. 决策与发布证据

Stable 以 §6 和 Active Spec 的门禁为准。下表记录本合同涉及的 #173 决策迁移；其余历史问题参见 [Open Questions](../decisions/open-questions.md)。

| ID | 入口 |
| --- | --- |
| `OQ-004`、`OQ-005` | [#173](https://github.com/wyz541/Kshift/issues/173) 已确认；见 [KS-RELEASE](../specs/release.md)。 |
| `OQ-006` | [#173](https://github.com/wyz541/Kshift/issues/173) 已确认；GitHub 环境强制与验证由 [#183](https://github.com/wyz541/Kshift/issues/183) 交付。 |
| `OQ-009` | [KS-OPS](../specs/operations.md) `BKP-015` 仍为 `pending`。`server:backup-restore` 的本机恢复证据不能作为离机副本或月度恢复演练证据；由 [#182](https://github.com/wyz541/Kshift/issues/182) 另行交付。 |
| `OQ-010` | [#173](https://github.com/wyz541/Kshift/issues/173) 已确认；首轮 P0 复盘见 [KS-CORE](../specs/core.md)，不替代 §6。 |

## 11. 关联

- [KS-RELEASE](../specs/release.md)
- [ADR-0007](../adr/0007-github-release-orchestrator.md)
- [Open Questions](../decisions/open-questions.md)
