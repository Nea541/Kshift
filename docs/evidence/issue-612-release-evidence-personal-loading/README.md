---
slug: /evidence/issue-612-release-evidence-personal-loading
title: Issue #612 — 修复 Release 证据协调器在个人空间主页的 readiness 判断
type: evidence
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - Release
  - Runtime Evidence
  - macOS
  - Personal Workspace
  - Regression
description: 修复 macOS Release runtime evidence coordinator 仅检查 activeModel.hasLoaded 导致默认个人空间主页 30 秒超时、无法生成截图与 metrics 的问题。
---

# Issue #612 — 修复 Release 证据协调器在个人空间主页的 readiness 判断

## 结论

PASS（Release macOS App 在默认个人空间主页 1.42s 内完成 screenshot + metrics 并正常退出；定向/全量 Swift tests、macOS/iOS Debug build、Release macOS build 与静态门禁全部通过）。

## Before / After

### Before

默认个人空间主页没有打开的 project Tab，`activeModel` 为 `nil`；coordinator 只检查 `model.activeModel?.hasLoaded == true`，等待 30 秒后失败：

```json
{
  "failure": "model or window did not become ready",
  "launch_to_evidence_ready_ms": 31966.427791630849,
  "model_loaded": false
}
```

- [Before metrics](before/release-metrics.json)

### After

Release macOS App 在默认个人空间主页下，Workspace bootstrap 完成后即可放行；`model_loaded=true`，`active_model_loaded=false` 如实记录当前是个人空间主页，截图成功：

```json
{
  "active_model_loaded": false,
  "launch_to_evidence_ready_ms": 1424.7194167692214,
  "model_loaded": true,
  "screenshot_bytes": 489350,
  "screenshot_error": null
}
```

- [After metrics](after/release-metrics.json)
- [After — Release App 个人空间主页截图](after/release-personal-home.png)

## 实现摘要

- `Sources/KshiftUI/Workspace/WorkspaceModel.swift`
  - 新增 `WorkspaceEvidenceReadiness.isReady(currentWorkspaceID:isBootstrapping:activeModelLoaded:)`：Workspace 未完成 bootstrap 或无 current workspace 时为 false；存在 active project model 时沿用 `activeModel.hasLoaded`；默认个人空间主页（无 active model）在 bootstrap 完成后为 true。
  - 新增 `WorkspaceModel.isReleaseEvidenceReady` 计算属性，供 App 与测试共享单一判断。
- `Apps/KshiftMacOS/MacReleaseEvidence.swift`
  - coordinator 等待 `model.isReleaseEvidenceReady` 而非只检查 `activeModel?.hasLoaded`。
  - metrics 同时记录 `model_loaded`（整体 readiness）与 `active_model_loaded`（是否存在已加载 project model），保留诊断可解释性并兼容 release gate 脚本的 `model_loaded` 字段。
- `Tests/KshiftCoreTests/WorkspaceIsolationTests.swift`
  - 新增 `testReleaseEvidenceReadinessCoversPersonalHomeAndLoadedProjectTab`，覆盖无 workspace、bootstrapping、个人主页、project model 未加载/已加载以及真实 bootstrap/openProject 路径。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 定向测试 | `WorkspaceIsolationTests` 24/24 | [workspace-isolation-tests.txt](commands/logs/workspace-isolation-tests.txt) |
| 全量 Swift tests | Core 385（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| Release macOS App capture | PASS — 1.42s；`model_loaded=true`、`screenshot_error=null`、489,350 bytes | [release-metrics.json](after/release-metrics.json) |
| Release macOS build | `** BUILD SUCCEEDED **` | [release-macos-build.txt](commands/logs/release-macos-build.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 801 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | 304 Markdown / 18 JSON / 301 unique slugs | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / reverse coverage passed | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #612`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 仅调整 Release evidence readiness 与 metrics；不改变个人空间默认主页、项目加载、欢迎页、任务数据或用户交互。
- 原有 project Tab 已打开场景仍以 `activeModel.hasLoaded` 为门槛；Workspace bootstrap 失败时仍 fail closed。
- 本次修复用于解除 #611 v0.5.1 release runtime gates 阻塞；完整 macOS 生命周期、Liquid Glass、Accessibility 与 Performance gates 由 #611 正式运行记录。
- Worktree 与 branch 暂保留，等待 PR 合并与用户验收。
