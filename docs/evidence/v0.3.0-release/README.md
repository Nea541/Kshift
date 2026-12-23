---
slug: /evidence/v0.3.0-release
title: Kshift v0.3.0 Stable release evidence
type: report
status: review
updated: "2026-12-23"
owner: "@wyz541"
keywords:
  - Kshift
  - v0.3.0
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
description: Records successful Kshift v0.3.0 Stable candidate, Draft, same-Draft Promote, runtime gates, published assets and local installation.
---

# Kshift v0.3.0 Stable release evidence

Issue: [#557](https://github.com/Nea541/Kshift/issues/557)
Release: [v0.3.0](https://github.com/Nea541/Kshift/releases/tag/v0.3.0)

## 结论

`v0.3.0` Stable 已成功发布。Server、macOS 和 source 使用同一 source commit；Draft 验证通过后只 Promote 同一个 Draft。Stable runtime gates 全部通过，官方 macOS 发布包已校验、签名验证并安装到本机。

Source commit：`28475c30514ff224250fa72c51a9457e2e811def`

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [51285049816](https://github.com/Nea541/Kshift/actions/runs/51285049816): PASS（source / server / macOS；iOS skipped） |
| Prepare Draft | [51309565635](https://github.com/Nea541/Kshift/actions/runs/51309565635): PASS |
| Verify Draft | [51310743855](https://github.com/Nea541/Kshift/actions/runs/51310743855): PASS |
| Promote same Draft | [51311022738](https://github.com/Nea541/Kshift/actions/runs/51311022738): PASS |
| GitHub Release | `v0.3.0`: non-draft，`prerelease=false`，published `2026-12-23T10:37:59Z` |
| Latest manifest | `release_status=promoted`，`version=0.3.0`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-23T10:37:54Z`；按 Issue #557 的单一 owner release 决策，`can_admins_bypass=false` 保持禁用 |
| Manifest SHA-256 | `01d3d20a467917a262108a3a68f86a356a170dfa5f038ba1a4ef5dd225fa3624` |
| Release evidence SHA-256 | `1bbaa9866b23012189bea27b5a7d3027ae536783d95b8d12b18c2273e636ab45` |

## Published assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.3.0-macos-arm64.dmg` | `1c4ad87c90a081023ee2e1d7471d1fa57acfe954ac08838ed8f117d6c16629c5` |
| `kshift-0.3.0-macos-arm64.zip` | `2e3bc87e3ab686a443570896f367f90ebce47f9b96e56736a544050fdf3e7c5e` |
| `kshift-0.3.0-server-macos-arm64.tar.gz` | `928141e4005e04b732fb83a7eeefa4607e7f858b1419654ece65c877f4fa4b88` |
| `kshift-0.3.0-source.tar.gz` | `fa4f1db3d6580654d215650b2da8a8c4c347ff3fe2eb45236a8372c319918b98` |
| `kshift-0.3.0-macos-runtime-evidence.json` | `9daf6b0ec976a42c36e58253f7e262ba5bfd1a18b7bc32a84dd705f022dc75be` |
| `kshift-0.3.0-server-runtime-evidence.json` | `bae4afdefb2271c951603bb2fcf8cca6abcd40b8af0cc1936de633c1778f2fc1` |
| `sbom.spdx.json` | `a818075b134d80866f6f310cf4d745e36601a1bcb664c28338efeb9b94e1f692` |
| `release-notes.md` | `37f13f72ad03258a5e6c0c9dfdb793205385107dd16d0548058eaca3f88b53a9` |

完整发行附件（含 fragment、manifest、evidence）清单见 [`published-SHA256SUMS`](./published-SHA256SUMS) 与 [`release-manifest.json`](./release-manifest.json)。

## Runtime gates

Server（PostgreSQL 18.6，`v0.2.0` 基线升级，schema version 3，24 migrations）：

- `health` — SERVING before/after restart，TLS
- `migration` — project rows preserved，migration digest recorded
- `backup-restore` — restore / rollback / project count / digest
- `startup-recovery` — LaunchAgent，SIGKILL，2 runs，event replay，revision advanced
- `logs` — stdout/stderr present，无敏感数据，无 panic，newsyslog config passed

macOS：

- `install` — Stable DMG，0.3.0 installed and launched
- `upgrade` — `v0.2.0` → `0.3.0`
- `uninstall` — isolated directory，process stopped
- `rollback` — `v0.2.0` restored and launched
- `liquid-glass` — light / dark / large-text / reduced transparency fallback
- `accessibility` — 301 elements / 0 issues / 0 missing / 0 duplicate
- `performance` — 3 iterations，avg 1719.97 ms，max 1895.69 ms

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

Light、Dark、Large Text、Accessibility、Upgrade 与 Performance 截图保存在本目录。

## Local installation

| 项目 | 结果 |
| --- | --- |
| Installed path | `/Users/wyz/Applications/Kshift.app` |
| Bundle identifier | `com.wyz541.kshift.mac` |
| Version / Build | `0.3.0` / `0.3.0` |
| Signature | ad-hoc，`codesign --verify --deep --strict` 通过 |
| Official artifact verification | DMG / ZIP SHA-256 与 `release-manifest.json`、`SHA256SUMS` 一致 |
| Launch | Demo Mode 启动成功，应用当前运行中 |

## 证据文件

- [`release-manifest.json`](./release-manifest.json)
- [`release-evidence.json`](./release-evidence.json)
- [`published-SHA256SUMS`](./published-SHA256SUMS)
- `release/evidence/` 下的 server / macOS runtime evidence
- 本目录的 AX 审计、命令摘要和发布截图

## 未覆盖

- 本记录未重新执行应用内 Check for Updates 或真实跨版本自动下载安装；自动检查和静默安装由 Issue #551 的实现与对应测试证据覆盖。
- Windows 与 iOS 不进入 Stable required platforms；iOS 仅内部测试，Windows 仅 Preview。
