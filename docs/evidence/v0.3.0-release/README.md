---
slug: /evidence/v0.3.0-release
title: Kshift v0.3.0 Stable runtime evidence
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
description: Records final Kshift v0.3.0 server and macOS runtime gate evidence generated from clean source commits on the internal Apple-silicon host.
---

# Kshift v0.3.0 Stable runtime evidence

Issue: [#557](https://github.com/Nea541/Kshift/issues/557)

## 结论

PASS — `v0.3.0` 的 server 与 macOS runtime evidence 已在 clean source tree 上通过全部 required gates，并纳入 `release/evidence/` 供 Release candidate 校验。Candidate、Draft、`verify-draft` 与 same-Draft Promote 在本文档提交后执行，未在生成 runtime evidence 时提前宣称发布完成。

## 源码绑定

| 平台 | Source commit | Input digest |
| --- | --- | --- |
| Server | `d62eac4592800d4fd65b5dc244ace4a07f94abef` | `2f09b1d8837b27e5b22be9e7c2aea6e6c41eeda05ef441dfe4ba88ae18878883` |
| macOS | `b6ab4fe6441629486dff2ae00601a9147b165260` | `37f9e6c8bf101db3737e9c13f7996c09e80120a6d27cb14175979f93ec6d93f0` |

两个 commit 都是最终 `v0.3.0` candidate commit 的祖先；`kshift-runtime-inputs-v1` 在 candidate checkout 上只校验平台源码输入摘要和构建身份，portable 验证由平台 workflow 完成。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.2.0` 升级，schema version 3，24 migrations，project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，2 runs，event replay，revision advanced |
| Server | `logs` | PASS — stdout/stderr present，无敏感数据，无 panic，newsyslog config passed |
| macOS | `install` | PASS — Stable DMG，0.3.0 installed and launched |
| macOS | `upgrade` | PASS — `v0.2.0` → `0.3.0` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.2.0` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — 301 elements / 0 issues / 0 missing / 0 duplicate |
| macOS | `performance` | PASS — 3 iterations，avg 1719.97 ms，max 1895.69 ms |

Host：macOS 27.0.1 arm64（MacBookPro18,2）；PostgreSQL 18.6（Homebrew）。

## 证据文件

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)
- Light、Dark、Large Text、Accessibility、Upgrade 与 Performance 截图保存在本目录。

## 未覆盖

- GitHub Release 的 candidate / prepare / verify-draft / promote run ID、最终 manifest、published asset SHA-256 和本机安装验收在发布流程完成后归档。
- Windows 与 iOS 不进入 Stable required platforms；iOS 仅内部测试，Windows 仅 Preview。
