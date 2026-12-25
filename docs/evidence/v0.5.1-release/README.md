---
slug: /evidence/v0.5.1-release
title: Kshift v0.5.1 Stable runtime evidence
type: report
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - Kshift
  - v0.5.1
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
description: Records Kshift v0.5.1 server and macOS runtime gate evidence, same-Draft promotion, published assets and official local app replacement.
---

# Kshift v0.5.1 Stable runtime evidence

Issue: [#611](https://github.com/Nea541/Kshift/issues/611)

Release: [v0.5.1](https://github.com/Nea541/Kshift/releases/tag/v0.5.1)

## 结论

`v0.5.1` Stable 已成功发布，并已用官方 macOS Release 资产替换本机 `~/Applications/Kshift.app`。本版本将 `v0.5.0` 之后的个人空间工作视图、标题栏项目切换、Workspace 成员边界、标签栏溢出、人员排期工具栏密度、游客本地优先同步规范与工具栏统计摘要删除带入 Stable。

Source commit：`135b5e089302b7ca653cabe4912fbd69b9580d2f`

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [51773515923](https://github.com/Nea541/Kshift/actions/runs/51773515923): PASS（source / server / macOS；iOS skipped） |
| Prepare Draft | [51774745406](https://github.com/Nea541/Kshift/actions/runs/51774745406): PASS |
| Verify Draft | [51774984590](https://github.com/Nea541/Kshift/actions/runs/51774984590): PASS |
| Promote same Draft | [51775303585](https://github.com/Nea541/Kshift/actions/runs/51775303585): PASS |
| GitHub Release | `v0.5.1`: non-draft，`prerelease=false`，`immutable=true`，Latest，published `2026-12-25T11:09:52Z` |
| Latest manifest | `release_status=promoted`，`version=0.5.1`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-25T11:09:47Z`，Promote run `51775303585` |
| Manifest SHA-256 | `ce7f62755e9924ba19b6646fdb7c50696b814103b95898f8e1213d3585a63213` |
| Release evidence SHA-256 | `2da54bd6f35746277eb417de24be730a28b91bf37ddf277fc3d8a588c6c5207b` |
| Published SHA256SUMS SHA-256 | `c6a747de4f36ffb2468380a5d53f90f6f88c0764661b85db0a9a0ff65ba750b6` |

完整已发布附件清单见 [`published-SHA256SUMS`](./published-SHA256SUMS)、[`release-manifest.json`](./release-manifest.json) 与 [`release-evidence.json`](./release-evidence.json)。

## Published assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.5.1-macos-arm64.dmg` | `e8c5f9046bf2eb8f299571dd7080fa8b38cbecdcaf45b083da9976e273c016b0` |
| `kshift-0.5.1-macos-arm64.zip` | `f5e631be449d6bfb0e0c0d1819fe7c2b8e0e1090b755d01caff62413d8455602` |
| `kshift-0.5.1-server-macos-arm64.tar.gz` | `3ea7ec514a4888d0fa8ef7df0db8e843973d5c2b4a3f8caef612840629b44f7c` |
| `kshift-0.5.1-source.tar.gz` | `b92d868a71f98e3020384d3efec4c08270ae92fa003cf108a54121e969979a06` |
| `kshift-0.5.1-macos-runtime-evidence.json` | `de9e106e29a4811110925e50079842c1a231ae08a27de8d3b58b01814d4c6991` |
| `kshift-0.5.1-server-runtime-evidence.json` | `ce9cb43d9c38b9a4c6cdd3bdd7a081188d350beda19bc10202fe8bdad251ac7d` |
| `sbom.spdx.json` | `fabaa4b64705dd7afc6ce25f2d594bb749ed7922e94d96f0b8f2e30428658303` |
| `release-notes.md` | `91312a0d979d038a7608b273e0a5f96709581ba9fce539040199659d86ae2df1` |

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.5.0` 升级，PostgreSQL 18.6，schema v3，project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，event replay，revision advanced |
| Server | `logs` | PASS — stdout present，无敏感信息 / panic，newsyslog config passed |
| macOS | `install` | PASS — Stable DMG，0.5.1 installed and launched |
| macOS | `upgrade` | PASS — `v0.5.0` → `v0.5.1` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.5.0` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — AX audit 256 elements / 0 issues |
| macOS | `performance` | PASS — 3 iterations，avg 1395.7ms，max 1441.3ms |

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

## Official artifact and local app verification

| 检查 | 结果 |
| --- | --- |
| 官方 macOS DMG / ZIP `codesign --verify --deep --strict` | 通过 |
| Bundle identifier / version / build | `com.wyz541.kshift.mac` / `0.5.1` / `0.5.1` |
| 官方附件 SHA-256 | DMG、ZIP、runtime evidence、server bundle、fragments、SBOM、manifest、release evidence、notes 与 checksums 校验通过；source asset 由 GitHub immutable digest 核对一致 |
| 本机替换 | `~/Applications/Kshift.app` 已替换为官方 `v0.5.1`，备份旧 `v0.5.0` 至 `build/local-app-backups/Kshift-0.5.0-20261225-191200.app` |
| 本机启动 | 官方 `Kshift` 启动成功；个人空间 → 人员排期加载正常 |
| 工具栏与 AX | 官方 App AX audit 282 elements / 35 interactive，0 issue、0 duplicate、0 missing；人员排期工具栏无统计摘要 |
| 官方 App 证据 | [people schedule screenshot](official-macos-people-schedule.png) / [AX JSON](official-macos-people-ax.json) |

## 本次变更

- 个人空间工作视图保持个人上下文，复用项目工作视图模板；项目切换入口移至标题栏，左侧导航聚焦工作视图与个人设置（#589、#591、#593）。
- Workspace 成员身份成为服务端权威属性；个人空间仅保留 Owner，人员排期、工作列表与聚合投影只显示当前 Workspace 的真实成员与授权项目（#596）。
- 任务标签栏按可用宽度完整展示全部标签，只有真实溢出才显示完整前缀 + `+N`（#604 / PR #606）。
- 个人空间人员排期工具栏压缩并嵌入搜索/只读刷新，移除任务/人员与周期统计摘要，保留唯一语义组与 overflow（#605 / PR #607、#609 / PR #610）。
- 新增游客本地优先与加密云同步规范：AES-256-GCM 本地加密、Keychain / DPAPI 密钥保护、显式登录同步、KMS 包装、outbox、冲突、设备撤销与威胁模型；本次仅包含规范，不包含运行时实现（#599 / PR #608）。
- 修复 macOS Release evidence coordinator 在默认个人空间主页的 readiness 误判，并同步 release gate AX 期望（#612 / PR #613）。

完整 UI Before/After 证据见 [`issue-604-tag-bar-overflow`](../issue-604-tag-bar-overflow/README.md)、[`issue-605-schedule-toolbar-density`](../issue-605-schedule-toolbar-density/README.md) 与 [`issue-609-remove-schedule-toolbar-count`](../issue-609-remove-schedule-toolbar-count/README.md)；合同见 [`local-first-sync-v1`](../../contracts/local-first-sync-v1.md)。

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
- 游客本地加密存储、登录会话与云同步目前仅完成规范与合同，不包含在本次客户端运行时。
- 自动安装仅在 macOS 落地；其他平台打开经批准的 Release 页面。
