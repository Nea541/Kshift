---
slug: /evidence/acceptance-231
title: Issue #231 GitHub Project Hub Acceptance Evidence
type: report
status: active
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Acceptance
  - GitHub
  - Project Tabs
  - Work List
  - Source Reader
  - controlled write
  - PostgreSQL
description: Records the controlled-fixture acceptance result for the Kshift GitHub project hub, including commands, screenshots, not-run boundaries and residual evidence risks.
---

# Issue #231 GitHub Project Hub Acceptance Evidence

## 结论

**通过（受控 fixture + 明确 not-run）。**

本次验收覆盖项目 Tabs、项目切换、自定义项目、GitHub Repository 导入/backfill、同步与 reconciliation、Work List 父子层级和多视图、Source Reader 原文隔离与多窗口、受控 GitHub 写入、权限/Freshness 语义、shared contract/FFI 编译兼容和文档门禁。

本次没有真实 GitHub App/OAuth sandbox 凭据，因此不能声明真实 GitHub live E2E 通过。真实 App/OAuth、live rate-limit、GHES、Windows 视觉交互、iOS physical device 和长时间 soak 的边界记录在 [not-run.md](not-run.md)。

## 构建身份

| 项目 | 值 |
| --- | --- |
| Source commit | `1304100ea101f63394e802c1646057ef5f910da3` |
| Branch | `issue/231-github-project-hub-acceptance` |
| Worktree | `/Users/wyz/repo/_worktrees/Kshift/issue-231-github-project-hub-acceptance` |
| macOS | 27.0.1，Build 26A434，Apple M1 Max / arm64 |
| Xcode / Swift | 27.2 / 6.4.2 |
| Rust / Cargo | 1.99.1 / 1.99.1 |
| PostgreSQL | 18.6，隔离临时本地集群 |
| iOS | iPhone 18 Pro Max，iOS 27.0 Simulator |

完整机器可读环境见 [environment.json](environment.json)。

## 验收矩阵

| 场景 | 实际 | 结论 |
| --- | --- | --- |
| Tab 隔离 | 每个 Tab 持有独立 `AppModel` / `WorkListSession`；筛选、选中、Peek、layout scroll anchor 和重启恢复隔离 | pass |
| 项目切换 | 已打开项目聚焦已有 Tab；未打开项目通过统一 launcher 打开；项目 Tabs UI 和模型去重通过 | pass |
| 自定义项目 | typed create 成功，并可在当前/新 Tab 打开 | pass |
| GitHub 导入 | Repository 选择、binding/重复导入复用、backfill checkpoint、fresh/stale/reauth 状态通过受控 fixture | pass |
| 同步与对账 | backfill、重复 trigger hint 去重、完整 reconciliation tombstone、权限和 freshness 通过临时 PostgreSQL integration；Webhook relay 不启用 | pass |
| 父子层级 | 原生 sub-issue 与 local parent/child、blocked/blocked_by/relates 分型；展开/折叠和父行汇总通过 | pass |
| 多视图一致 | List/Table/Board/Timeline 共享同一 Work Item projection、筛选、状态和关系 | pass |
| 原文窗口 | Peek hand-off 使用稳定 source identity；macOS modeless windows 和 iOS compact sheet 打开/关闭恢复上下文 | pass |
| 多原文窗口 | 同一 source 默认聚焦、显式 copy 生成独立实例；不同 source/project 可并行；窗口内 freshness 独立展示 | pass |
| 原文隔离 | RAW sentinel 只出现在 SourceReaderPage；WorkItem/Peek request 不含 RAW；Kshift derived sentinel 不进入原文 body | pass |
| 受控写入 | command id 幂等、digest conflict、403/429/5xx/timeout 分类、unknown 禁止 retry、审计脱敏；Issue/PR confirmed 和四状态 UI 通过 | pass |
| 权限隔离 | Kshift/GitHub/App 权限交集拒绝未授权 repository；unauthorized 不返回内容；stale/reauth 恢复入口通过 | pass |
| 文档影响 | Active Spec、Protocol/GitHub contract、FAQ、Release note、capability/UI mapping 已复核；R0/docs/spec/capability/platform 门禁通过 | pass |
| Windows shared contract/FFI | `x86_64-pc-windows-gnu` 下 `kshift-contract` 和 `kshift-ffi` `cargo check` 通过 | pass |

机器可读矩阵、证据引用和阻断字段见 [acceptance-matrix.json](acceptance-matrix.json)。

## 自动化结果

| 检查 | 结果 |
| --- | --- |
| Swift focused Acceptance filter | 43 tests，0 failures |
| Acceptance sentinel tests | 2 tests，0 failures |
| Swift full suite | KshiftCore 121（3 skipped）、KshiftFFI 2、Adapter 6；0 failures |
| macOS build | BUILD SUCCEEDED |
| iOS build | BUILD SUCCEEDED |
| iOS compact core UI | 8 tests，0 failures |
| iOS GitHub write UI | 6 tests，0 failures |
| Cargo fmt / clippy | passed |
| Cargo workspace with PostgreSQL 18.6 | 195 tests across 39 suites，0 failures |
| `github_sync_integration` | 4 tests，0 failures |
| `github_write_integration` | 5 tests，0 failures |
| migration / restart integration | 各 1 test，0 failures |
| R0 / docs / Spec governance | passed |
| Capability catalog | 42 capabilities，29 RPCs |
| UI boundaries | 2 platforms，45 mappings，4 exceptions |
| Platform boundaries | passed |
| Issue relation audit #224–#231 + #252/#253 | 10 subjects，0 errors，0 warnings |
| Worktree audit | 9 task worktrees：5 cleanup candidates，3 manual review，1 active；本次未删除任何 worktree |

逐项命令和实际计数见 [commands.log](commands.log)。

## 新增 Acceptance 测试

[`Tests/KshiftCoreTests/Acceptance231SentinelTests.swift`](../../../Tests/KshiftCoreTests/Acceptance231SentinelTests.swift) 只增加验收断言，不修改产品行为：

1. `RAW_GITHUB_SENTINEL_231` 不进入 WorkItem 或 Peek request，`DERIVED_KSHIFT_SENTINEL_231` 不进入 Source Reader 原文。
2. `unknown` GitHub operation 只能 reconcile，普通 retry 返回 conflict，不会自动重发非幂等写入。

## 截图索引

完整路径、字节数和 SHA-256 见 [screenshots.json](screenshots.json)。本次新增的当前构建截图：

![macOS GitHub import backfill](screenshots/macos/github-import-backfill.png)

![macOS Work List restoration](screenshots/macos/work-list-restoration.png)

以下 merged evidence 被复用，没有重复造图：

- Project Tabs：`docs/evidence/project-tabs/macos-project-tabs.png`
- Work List List/Table/Board/Timeline/Peek：`docs/evidence/work-list/`
- Work List restoration：`docs/evidence/work-list-restoration/`
- Source Reader 多窗口、stale 和 iOS sheet：`docs/evidence/source-reader/`
- GitHub import fresh/stale/unauthorized 和 iOS compact：`docs/evidence/issue-252-github-import/`
- GitHub write Issue/PR confirmed 和 pending/confirmed/failed/unknown：`docs/evidence/issue-230-github-write-ui/screenshots/`

## 环境与数据

- UI fixture：deterministic `DemoKshiftClient`、`DemoGitHubImportBoundary`、`DemoSourceReaderBoundary`。
- Server fixture：`github_sync_integration` / `github_write_integration` 的 mock `GitHubSource`，实际连接临时 PostgreSQL 18.6。
- Logical fixture：受控项目 Tabs、授权/未授权 repository、Discussion、Issue/sub-issue、PR、Commit、Check、stale/deleted/unauthorized、write pending/confirmed/failed/unknown。见 [fixtures/acceptance-cases.v1.json](fixtures/acceptance-cases.v1.json)。
- 所有 GitHub 对象和用户均为测试 fixture；没有 secret 或私有正文进入仓库。

## Not Run

必须阅读 [not-run.md](not-run.md)。关键未运行项：

- 真实 GitHub App installation/JWT/token exchange。
- 真实 user OAuth authorization-code、token refresh/revoke。
- 真实 GitHub.com repository listing、backfill、rate-limit 和 write sandbox。
- GHES 3.18 qualification。
- Webhook relay live path；v1 不要求。
- Windows gpui 视觉交互；#231 只要求 shared contract/FFI 编译兼容。
- iOS physical device。
- macOS GitHub write confirmation 的独立交互截图；shared SwiftUI write surface 已由 iOS UI tests 覆盖。
- Instruments 长时间内存/多窗口 soak。

## 已知证据风险

`docs/evidence/issue-252-github-import/SHA256SUMS` 引用了未提交的历史 `commands.log`，因此该目录整体 `shasum -c` 返回 1；其中所有实际存在的截图和 JSON 均通过校验。本次 Acceptance 已重新执行 GitHub import/sync/write 相关命令并记录在本地 `commands.log`，该证据卫生问题不改变功能结论，但应在后续清理历史 evidence 时修复。

Source Reader 的 `macos-multi-discussion-a.png` 与 `b.png` SHA-256 相同，不能单独证明不同滚动偏移；本次通过独立 window identity tests、不同 source/project contact sheet 和 per-window ViewModel 结构证明多实例隔离，不把该截图当作滚动偏移证明。

## Worktree / cleanup / close gate

- 当前 Acceptance worktree 和 branch 保留，PR 使用 `Part of #231`。
- 本次不关闭 Issue #231，不删除任何 worktree，不运行 close gate。
- 其他 #225–#230、#252/#253 worktree 的 cleanup 状态以 `audit_worktrees.py` 输出为准；需要 owner 单独批准后才能清理。
- 本 Acceptance PR 合并后，Issue owner 再回写最终结论并将 Project #9 `#231` 设为 `In Review`。

## 回滚

本 PR 只增加 Acceptance tests 和 `docs/evidence/acceptance-231/` 证据。回滚可删除这些 Acceptance-only 文件；不得回滚已合并的 #225–#230、#252/#253 产品实现，不得删除已产生的 GitHub operation/audit/tombstone 或用户项目数据。
