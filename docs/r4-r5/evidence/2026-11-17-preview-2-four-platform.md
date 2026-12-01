---
slug: "/docs/r4-r5/evidence/2026-11-17-preview-2-four-platform"
title: "R4/R5 four-platform Preview 2 Draft and Promote evidence"
type: "evidence"
status: "review"
updated: "2026-11-30"
keywords:
  - Preview 2
  - Draft
  - Promote
  - four-platform
  - attestation
  - checksums
description: "记录 v0.1.0-preview.2 四平台 Draft prepare、byte verification、attestation 和 same-Draft Promote 的远端证据。"
---

# R4/R5 four-platform Preview 2 Draft and Promote evidence

结论：`v0.1.0-preview.2` 的四平台 Draft、byte verification、manifest、SBOM、attestation 和 same-Draft Promote 已在 2026-11-17 实际执行并通过。该结论只覆盖 Preview，不把 Stable 签名、安装或分发门禁判定为通过。该 Preview 已被 `v0.1.0` 和 `v0.2.0` Stable 取代。

本文于 2026-11-30 由 Issue #174 补录。数据取自 [Issue #97](https://github.com/wyz541/Kshift/issues/97)、[Acceptance #98](https://github.com/wyz541/Kshift/issues/98) 的正文和评论，以及 [PR #99](https://github.com/wyz541/Kshift/pull/99)。本文没有重新运行 workflow。

## 来源

| 来源 | 内容 |
| --- | --- |
| [Issue #97](https://github.com/wyz541/Kshift/issues/97) | Task 范围、非目标，以及 2026-11-17、2026-11-18 的完成评论 |
| [Acceptance #98](https://github.com/wyz541/Kshift/issues/98) | 验收矩阵、环境、平台 digest、阻断问题和结论 |
| [PR #99](https://github.com/wyz541/Kshift/pull/99) | `release_notes_commit` 输入、`release/notes/v0.1.0-preview.2.md` 和 PostgreSQL CI 安装步骤的网络重试；合并 commit `b2cdea6f02cb8ac5877bda12d1352300e6be2972` |
| [#9 评论](https://github.com/wyz541/Kshift/issues/9#issuecomment-6948896716) | Preview 2 Promote 完成摘要和剩余阻断 |

## Runs

| 阶段 | Workflow | Run ID | Workflow commit | 结果 | 来源 |
| --- | --- | ---: | --- | --- | --- |
| Candidate | Release candidates | [`43896233627`](https://github.com/wyz541/Kshift/actions/runs/43896233627) | `96afb71a757c0f8c2f38984f1bc12536a60cefa8` | Passed | #97 背景 |
| Draft prepare | Release orchestrator | [`44088025788`](https://github.com/wyz541/Kshift/actions/runs/44088025788) | `b2cdea6f02cb8ac5877bda12d1352300e6be2972` | Passed | #98 验收矩阵 |
| Verify and Promote same Draft | Release orchestrator | [`44088762275`](https://github.com/wyz541/Kshift/actions/runs/44088762275) | `b2cdea6f02cb8ac5877bda12d1352300e6be2972` | Passed | #98 验收矩阵 |
| CI | Operations CI | [`44087551912`](https://github.com/wyz541/Kshift/actions/runs/44087551912) | `05f8ecc17c5f4babde740df747acbd47785cb921`（PR #99 head） | Passed | #98 证据段 |

2026-11-30 用 `gh run view` 复核：三个 Release run 的 `conclusion` 均为 `success`，`event` 均为 `workflow_dispatch`；CI run 的 `conclusion` 为 `success`。head commit 与上表一致。

## Release

| 项目 | 值 | 来源 |
| --- | --- | --- |
| Tag | `v0.1.0-preview.2` | #97、#98 |
| Release URL | https://github.com/wyz541/Kshift/releases/tag/v0.1.0-preview.2 | #98 |
| Source commit | `96afb71a757c0f8c2f38984f1bc12536a60cefa8` | #98 |
| Release note | `release/notes/v0.1.0-preview.2.md`，来自 commit `b2cdea6f02cb8ac5877bda12d1352300e6be2972` | #98、PR #99 |
| Release note SHA-256 | `60b9458ca321b629ba7cd60be9d7dcf4268b5b601e816229dfe020397c324cfc` | #98 |
| `isPrerelease` | `true` | #98 |
| `isImmutable` | `true` | #98 |
| Tag target | `96afb71a757c0f8c2f38984f1bc12536a60cefa8` | #98 |
| Assets | 14 | #98 |

## 验证结果

| 检查 | 结果 | 来源 |
| --- | --- | --- |
| Draft 内容 | 14 个 assets，涵盖 server、macOS DMG/ZIP、iOS IPA、source、manifest、SBOM、notes 和 checksums | #98 |
| `sha256sum -c SHA256SUMS` | 14/14 entries passed | #97、#98 |
| `kshift-release.mjs validate --mode draft` | `status=passed`，`assets=7`，platforms 为 ios、macos、server、source | #98 |
| `kshift-release.mjs verify-assets` | `status=passed`，`assets=7` | #98 |
| `gh attestation verify` | macOS DMG、macOS ZIP、iOS IPA、server bundle 和 source archive 5/5 verified | #97、#98 |
| Same-Draft Promote | verify-draft 和 promote-same-draft passed；Release 不再是 Draft | #98 |

## Platform digests

| Platform | Asset | SHA-256 |
| --- | --- | --- |
| iOS | `kshift-0.1.0-ios-arm64.ipa` | `da2f4f63f0e01c6a8a30485bb6dd8cdc49abd851b572969532d28185b2cff7e1` |
| macOS | `kshift-0.1.0-macos-arm64.dmg` | `6afbfcf6da007e569019056f19e0afd6bcca6b9e4a299edd35e3278ed5f93192` |
| macOS | `kshift-0.1.0-macos-arm64.zip` | `90a83dd915acb812ba72ad0e116dda294051625a782c2f3d0e15e5c2b910b254` |
| Server | `kshift-0.1.0-server-macos-arm64.tar.gz` | `1b51edc0e8ee8b09ebff563ece37b04b9c8e24b45745185b799a0f9643b47a7a` |
| Source | `kshift-0.1.0-source.tar.gz` | `597af241f82c2540e3abf8ba8c51987cec95cbe741edca158fc8fd90e3fcd753` |

digest 原文见 #98 的 “Platform digests” 段。

## Coverage Boundary

已覆盖：

- 平台：server（macOS arm64 bundle）、macOS（DMG 和 ZIP）、iOS（IPA）和 source。
- 步骤：candidate fragments 进入同一 Draft、byte verification、manifest contract、asset verification、build attestation、same-Draft Promote 和 Release 状态读取。
- 执行环境：GitHub hosted runners（`ubuntu-latest`）；macOS/iOS candidate 来自已有 macOS runner 产物。

未覆盖，不写成通过：

- Stable Release。
- macOS 签名和 notarization；macOS/iOS 资产为 unsigned。
- iOS 分发签名和 TestFlight。
- 干净主机和实体设备的安装、升级和回滚。
- 开发机之外的加密备份、职责分离和 R3 最终签收。
上述未覆盖项来自 #97 非目标、#98 “阻断问题” 和 “Scope boundary”，以及 #9 关闭评论。

已覆盖平台只有上面列出的四个；#97、#98 和 PR #99 没有记录 Windows 资产，因此本文不对 Windows 作任何结论。

## 后续状态

`v0.1.0-preview.2` 只作为历史 Preview 保留。它已被 `v0.1.0` Stable（[#139](https://github.com/wyz541/Kshift/issues/139)，2026-11-27 发布）和 `v0.2.0` Stable（[#167](https://github.com/wyz541/Kshift/issues/167)，2026-11-27 发布）取代。Stable 证据见 [stable-v0.1.0-final](../../evidence/stable-v0.1.0-final/README.md) 和 [v0.2.0-release](../../evidence/v0.2.0-release/README.md)。
