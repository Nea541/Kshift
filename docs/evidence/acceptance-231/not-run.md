---
slug: /evidence/acceptance-231/not-run
title: Issue #231 Not Run
type: evidence
status: active
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Acceptance
  - not-run
  - GitHub
  - live sandbox
description: Lists the external, platform and soak checks that were not run during Issue #231 controlled-fixture acceptance.
---

# Issue #231 Not Run

本次验收结论只能表述为“受控 fixture 通过，并带明确 not-run 边界”，不能表述为真实 GitHub live E2E 通过。

| 项目 | 状态 | 原因 | 后续入口 |
| --- | --- | --- | --- |
| 真实 GitHub App installation / JWT / installation token exchange | not-run | 当前 host 没有可用的 GitHub App private key、installation ID 和测试组织授权 | #228/#252 |
| 真实 GitHub App user authorization / OAuth code exchange / token refresh / revoke | not-run | 当前 host 没有 GitHub OAuth callback、client secret 和测试身份 | #228/#252 |
| 真实 GitHub.com repository listing、首次 backfill、incremental polling 和 rate-limit soak | not-run | 没有 live GitHub sandbox；使用 provider fixture、临时 PostgreSQL 18.6 和 deterministic DemoClient 验证语义 | #228/#252/#231 |
| 真实 GitHub Issue/Discussion/comment/PR 写入 | not-run | 没有用户 GitHub authorization 和可写测试仓库；server HTTP fixture 与 UI operation fixture 已通过 | #230/#231 |
| 真实 GitHub Webhook relay | not-run / not required | #225 已决定 Webhook relay 后置，v1 正确性依赖 polling/reconciliation；本次只验证 trigger hint 去重与 reconciliation | #225，#228 |
| GHES 3.18 qualification | not-run | v1 只验收 GitHub.com 路径；当前没有 GHES 实例 | #225/#228 |
| Windows gpui 完整视觉和交互 | not-run | #231 明确只要求 shared contract/FFI 编译兼容；视觉交互由 #194/#197 后续负责 | #194/#197 |
| iOS physical device | not-run | 本次使用 iPhone 18 Pro Max / iOS 27.0 Simulator | #253/#231 |
| macOS 单独的 GitHub write confirmation 交互截图 | not-run | iOS compact 已验证同一 shared SwiftUI write surface；macOS 当前构建、导入主路径和 Work List/Peek 主路径已截图。交互差异仍建议后续人工复验 | #230/#231 |
| Instruments memory leak / 多窗口长时间 soak | not-run | 未建立稳定的 Instruments 采集窗口；Source Reader registry 和窗口生命周期由单元测试覆盖 | #229/#231 |
| 真实大仓库和大数据集性能 | not-run | 未配置可公开使用的 GitHub repository fixture；Work List 使用 bounded projection tests | #228/#231 |

## 环境限定结论

允许的最终结论为：

> **通过（受控 fixture + 明确 not-run）。**

不得改写为：

> 真实 GitHub live E2E 通过。

现有 merged evidence 的完整性说明：

- `docs/evidence/source-reader/manifest.json` 的 8 个文件全部通过 SHA/字节校验。
- `docs/evidence/work-list-restoration/SHA256SUMS` 全部通过。
- `docs/evidence/issue-252-github-import/SHA256SUMS` 的所有现有截图和 JSON 通过，但清单引用了一个未提交的历史 `commands.log`，因此该目录的整体 `shasum -c` 返回 1；本次 Acceptance 已重新执行相关命令并记录在 `commands.log`。
