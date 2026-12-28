---
slug: /evidence/v0.7.0-release
title: Kshift v0.7.0 Stable runtime evidence
type: report
status: review
updated: "2026-12-28"
owner: "@Nea541"
keywords:
  - Kshift
  - v0.7.0
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
  - Workspace
description: Records Kshift v0.7.0 server and macOS runtime gate evidence, same-Draft promotion, published assets and official local app replacement.
---

# Kshift v0.7.0 Stable runtime evidence

Issue: [#639](https://github.com/Nea541/Kshift/issues/639)

Release: [v0.7.0](https://github.com/Nea541/Kshift/releases/tag/v0.7.0)

## 结论

`v0.7.0` Stable 已成功发布，并已用官方 macOS Release 资产替换本机 `~/Applications/Kshift.app`。本版本将 Workspace 页面内管理与设置（#625、#627）以及 Workspace 链接邀请 / Apple 身份协议基础（#631、#632）带入 Stable。

Source commit：`d91de27548f03281369dd2e6892f0b821b836a7d`

> 链接邀请（7 天、单次、可撤销）与 Sign in with Apple 真实登录/账号关联在本版本仍只是协议基础；#633、#634、#635、#636 尚未完成，不将协议能力宣称成用户可用功能。

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [52243523521](https://github.com/Nea541/Kshift/actions/runs/52243523521): PASS（source / server / macOS；iOS skipped） |
| Prepare Draft | [52244944629](https://github.com/Nea541/Kshift/actions/runs/52244944629): PASS |
| Verify Draft | [52245538263](https://github.com/Nea541/Kshift/actions/runs/52245538263): PASS |
| Promote same Draft | [52246960349](https://github.com/Nea541/Kshift/actions/runs/52246960349): PASS |
| GitHub Release | `v0.7.0`: non-draft，`prerelease=false`，`immutable=true`，Latest，published `2026-12-28T07:23:56Z` |
| Latest manifest | `release_status=promoted`，`version=0.7.0`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-28T07:23:13Z`，Promote run `52246960349` |
| Verified Draft inventory | `verified-draft-attachments-1`，SHA-256 `ad4226a7f8f0a9b1f130708b7b787f4868100ee9021c1b30ca01c4ff67f7ff2f`（artifact ZIP SHA-256 `e747775dc5dcfa1c972a60ce5d2253e1dc57b27e9ee4b137adedc719f222e793`） |
| Verified Draft manifest SHA-256 | `9e5d2d85eeebe0d0fd69784a3c38cd9e4240d59e49547e23052ccb7074beff5f` |
| Promoted manifest SHA-256 | `dd4c4e373973ac1920c0485b89cd7e2e2310a45f31777a6b701f47bf27b8d7b5` |
| Release evidence SHA-256 | `30853425e1ab322bf3cc5d2f63b009c5c1908b86ff66dc62f258ef172cc8de8f` |
| Published SHA256SUMS SHA-256 | `151bd4d8053f7ce9ba5ec07ef9f53c0b36556b7722658c98ac125a67827c90a5` |

完整已发布附件清单见 [`published-SHA256SUMS`](./published-SHA256SUMS)、[`official-assets-verification.txt`](./commands/official-assets-verification.txt)、[`release-manifest.json`](./release-manifest.json) 与 [`release-evidence.json`](./release-evidence.json)。

## Published manifest assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.7.0-macos-arm64.dmg` | `65c4386a227e974cb17623d86b5e86004d089c6dd9a5ed36b56e3f8e2b8e874e` |
| `kshift-0.7.0-macos-arm64.zip` | `56449c077b1f5bce3d201c438f0e25112f290860a25c22b3361d08ba4f6b1c78` |
| `kshift-0.7.0-macos-runtime-evidence.json` | `77966c7ea758d4bfac5ac487c550450efd77b92ea7e41c6cb3af2f2f6260f704` |
| `kshift-0.7.0-server-macos-arm64.tar.gz` | `880f54e412b767b84ba68c0ed7fd43a6f392e0737263e0f9b3f478bdba70343b` |
| `kshift-0.7.0-server-runtime-evidence.json` | `48601c0174efdb942832329d48d35e3fa55ca03bb122ffda32c0bf315b1c7f87` |
| `kshift-0.7.0-source.tar.gz` | `0f3932c4f216d9522cc38e281e86990daa090a5a5d293b2988d23e31b612bc67` |
| `sbom.spdx.json` | `4347e50e47e09aa641e5e130fc99bdc5cfe375b4e87fcb507a690c5913b4c075` |
| `release-notes.md` | `5f8830d63849c5ef3dd97b0c090fcfee2bc23ea8b126e4143cd3c610be6a0511` |

发布共 14 个附件。`verify-draft` / `promote` CI 对完整下载集合执行 `sha256sum -c SHA256SUMS`，13/13 通过；14/14 附件与 GitHub immutable digest 一致。本地复验了 12 个非 source 包附件（12/13，source 415 MiB 未重复下载，以 GitHub immutable digest 与 CI verify 结果为准）。macOS DMG/ZIP、server bundle 与 source archive 的 3/3 provenance attestation 通过。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.6.0` 升级，PostgreSQL 18.6，schema v3，24 migrations，project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，event replay，revision advanced |
| Server | `logs` | PASS — stdout present，无敏感信息 / panic，newsyslog config passed（runtime 未执行） |
| macOS | `install` | PASS — Stable DMG，0.7.0 installed and launched |
| macOS | `upgrade` | PASS — `v0.6.0` → `v0.7.0` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.6.0` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — external AX audit 257 elements / 0 issues |
| macOS | `performance` | PASS — 3 iterations，avg 1560.2ms，max 1580.6ms |

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)（`source.input_sha256=7915a8a8af90078deda4106f3ff2f2615fb9e541bd07dfca9999eb1faada849d`）
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)（`source.input_sha256=99ad9ec2950b17d70946e19882fc596bb6be0b5ba44fd9a295923ef7249fbc4e`）
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`commands/server-runtime-evidence-verification.json`](./commands/server-runtime-evidence-verification.json)
- [`commands/macos-runtime-evidence-verification.json`](./commands/macos-runtime-evidence-verification.json)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

## Official artifact and local app verification

| 检查 | 结果 |
| --- | --- |
| 官方 macOS DMG / ZIP `codesign --verify --deep --strict` | 通过 |
| Bundle identifier / version / build / display name | `com.wyz541.kshift.mac` / `0.7.0` / `0.7.0` / `Kshift` |
| 官方附件 | 14/14 与 GitHub `immutable=true` digest 一致；CI 13/13 `SHA256SUMS` 通过；3/3 attestation 通过 |
| 本机替换 | `~/Applications/Kshift.app` 已替换为官方 `v0.7.0`，旧 `v0.6.0` 备份至 `build/local-app-backups/Kshift-0.6.0-20261228-152717.app` |
| 本机启动 | 官方 `Kshift` 启动成功；Demo 主视图 `model_loaded=true`，`screenshot_error=null`，ready 1310.8ms |
| 官方 App 证据 | [官方 App 启动截图](official-macos-launch.png) / [launch metrics](official-macos-launch-metrics.json) / [官方资产验证](commands/official-macos-verification.txt) |

官方 App 验收使用隔离 defaults suite（`com.wyz541.kshift.v070.release.verify`）与 Demo client（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`、`KSHIFT_AUTO_UPDATE_CHECK=0`），测试实例已在验收后退出。

## 本次变更

- Workspace 管理与设置改为页面内 utility Tab，去重、持久化、关闭回退与 Workspace 隔离完成；不再使用模态 sheet / 嵌套 sheet（#625 / PR #626）。
- Workspace Management 对齐 Notion 式原生表单：General 可编辑并支持保存/撤销，个人空间提供团队协作 CTA，团队 Owner/Admin 复用既有权威成员邀请路径与只读权限矩阵（#627 / PR #628）。
- 完成 Workspace 链接邀请与 Apple 身份 Active Spec / 合同（#631 / PR #637）以及 protobuf、domain/contract、Rust Client、FFI/C ABI、Swift Core、capability catalog 与 fixtures 的协议基础（#632 / PR #638）。
- 链接邀请与 Sign in with Apple 的真实服务端/UI 交互仍在 #633、#634、#635 与 Acceptance #636；本版本不包含该用户功能的启用。

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名，未做 Developer ID / notarization。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
- 7 天链接邀请与 Sign in with Apple 登录/账号关联尚未启用；本版本只发布 additive 协议与客户端边界。
- 自动安装仅在 macOS 落地；其他平台打开经批准的 Release 页面。

## Worktree

- Release prep worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-639-v070-stable-release`（branch `issue/639-v070-stable-release`）
- Release record worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-639-v070-release-record`（branch `issue/639-v070-release-record`）
- 两个 Worktree 和 branch 均保留，等待 `@Nea541` 明确清理批准；Issue #639 暂不关闭。
