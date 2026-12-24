---
slug: /evidence/v0.4.0-release
title: Kshift v0.4.0 Stable runtime evidence
type: report
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Kshift
  - v0.4.0
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
description: Records Kshift v0.4.0 server and macOS runtime gate evidence generated from clean source commits on the internal Apple-silicon host.
---

# Kshift v0.4.0 Stable runtime evidence

Issue: [#572](https://github.com/Nea541/Kshift/issues/572)

## 结论

PASS — `v0.4.0` 的 server 与 macOS runtime evidence 已在 clean source tree 上通过全部 required gates，并纳入 `release/evidence/` 供 Release candidate 校验。Candidate、Draft、`verify-draft` 与 same-Draft Promote 在本文档提交后执行，本文不提前宣称发布完成。

## 源码绑定

| 平台 | Source commit | Input digest |
| --- | --- | --- |
| Server | `804a4efc4642d7765f20c1249903591cbdf99cff` | `2f09b1d8837b27e5b22be9e7c2aea6e6c41eeda05ef441dfe4ba88ae18878883` |
| macOS | `1aa0f6ca8bead7a9996651fac78e37436e96abc7` | `71f5c01d3452afedaf71e136cb2fac6cdd27c31a136e2786d2419d58b4f361dc` |

两个 commit 都是最终 `v0.4.0` candidate commit 的祖先；`kshift-runtime-inputs-v1` 在 candidate checkout 上只校验平台源码输入摘要和构建身份，portable 验证由平台 workflow 完成。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.3.0` 升级，schema version 3，24 migrations，project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，2 runs，event replay，revision advanced |
| Server | `logs` | PASS — stdout/stderr present，无敏感数据，无 panic，newsyslog config passed |
| macOS | `install` | PASS — Stable DMG，0.4.0 installed and launched |
| macOS | `upgrade` | PASS — `v0.3.0` → `0.4.0` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.3.0` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — 297 elements / 0 issues / unique identifiers |
| macOS | `performance` | PASS — 3 iterations，avg 1824.26 ms，max 1858.86 ms |

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

## 发布就绪修复

- 恢复 full-height workspace toolbar 在 board / calendar / table 视图中的唯一 filter 入口（`mac-workspace-filter-button`），避免与 PeopleSchedule / WorkList 的视图级 filter 重复；外部 AX audit 验证唯一、无重复 identifier。
- 更新 server runtime gate fixture：当 previous Stable 已包含 Workspace schema 时先创建 `workspace` / `workspace_member` 再创建 fixture project；仍兼容无 Workspace schema 的旧 previous bundle。

## Before / After 视觉证据

- Before：[full-height 看板缺少唯一 filter 入口](./before/macos-board-missing-filter.png)
- After：[full-height 看板恢复唯一 filter 入口](./macos-liquid-glass-light.png)

## 发布状态

- Candidate：待 `release-candidates.yml` 使用 `stable` / `0.4.0` 运行。
- Draft / verify-draft / Promote：待 candidate 成功后依次运行并记录 run ID、manifest SHA-256、release evidence 与最终附件清单。
- 当前尚无 `v0.4.0` GitHub Release；最终发布记录将通过后续 evidence PR 补入。

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
