---
slug: /evidence/issue-252-github-import
title: GitHub 导入、Binding 与首次回填证据
type: reference
status: active
updated: "2026-12-02"
keywords:
  - GitHub
  - Import
  - Repository
  - Binding
  - Backfill
  - Evidence
description: 记录 #252 的 server/FFI/client/UI 验证、截图、恢复状态和未运行边界。
---

# GitHub 导入、Binding 与首次回填证据

## 结论

#252 已把 Project Launcher 的 `PendingGitHubImportBoundary` 替换为真实 `GitHubImportBoundary` 路径：

```text
SwiftUI Project Launcher
→ KshiftCore GitHubImportClientProtocol
→ kshift-ffi JSON ABI
→ kshift-client GitHubService
→ kshift-server GitHubApi
→ PostgreSQL binding/sync state
```

UI 不直接访问 GitHub HTTP。Repository 候选由 server 计算 App installation、当前用户 GitHub repository permission 和 Kshift admin 权限交集；项目与 stable binding 在单事务中创建或复用；首次回填通过真实 checkpoint 字段展示。

真实 GitHub App sandbox 未配置，因此截图使用 `KSHIFT_DEMO_MODE=1` 的确定性 UI fixture。server/PostgreSQL 集成测试使用 GitHub provider fixture，但不声称已执行真实 GitHub.com 安装、OAuth 和仓库回填。

## 视觉证据

![GitHub import evidence contact sheet](evidence-contact-sheet.png)

### macOS

- `macos/repository-selection.png`：Repository 搜索、选择、创建新项目/已有项目目标确认和 binding 提交。
- `macos/backfill.png`：Project Tab 与顶部 banner 显示 `4/5` streams、pending checkpoint 和真实进度条。
- `macos/fresh-tab.png`：完整 backfill 后显示 GitHub Repository、source 和“已同步”。
- `macos/stale.png`：stale 状态显示“同步已过期”、pending checkpoint 和“立即对账”。
- `macos/unauthorized.png`：用户授权失效时只显示恢复入口，不展示未经授权的 Repository。
- 对应 `*.json` 为 macOS evidence harness 的截图字节数和 readiness 指标。

### iOS compact

- `ios/repository-selection.png`：同一共享 SwiftUI 导入流程的 compact 布局。
- `ios/backfill.png`：compact Project Tab 与首次回填进度。
- `ios/reauthorization.png`：reauthorization 状态和恢复动作。
- `ios/stale.png`：stale recovery banner 与“立即对账”。

## 自动化验证

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| Swift 全量 | `KSHIFT_FFI_PATH=$PWD/.build/ffi/macos/libkshift_ffi.a swift test` | PASS；119 tests，3 skipped，0 failures |
| Rust workspace | `TEST_DATABASE_URL=... cargo test --workspace --offline` | PASS |
| GitHub PostgreSQL integration | `TEST_DATABASE_URL=... cargo test -p kshift-server --test github_sync_integration -- --nocapture` | PASS；4 tests |
| FFI | `cargo test -p kshift-ffi --offline` | PASS；15 tests |
| Rust format | `cargo fmt --all -- --check` | PASS |
| Rust lint | `cargo clippy --workspace --all-targets --offline -- -D warnings` | PASS |
| Proto lint | `buf lint` | PASS |
| Proto compatibility | `buf breaking --against '.git#branch=main'` | PASS |
| macOS build | `make mac-build` | PASS |
| iOS build | `make ios-build` | PASS |
| iOS UI | `KshiftProjectTabsUITests` on dedicated iPhone 18 Pro Max simulator | PASS；5 tests across isolated reruns；一次聚合运行的 runner 曾重启，单独重跑 reauthorization 后通过 |
| R0 | `./scripts/check-r0.sh` | PASS |
| Docs | `python3 scripts/check_docs.py` | PASS；115 Markdown，7 JSON，112 unique slugs |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS；8 Active Specs，482 unique rules |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS；42 capabilities，29 RPCs |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS；45 mappings，4 exceptions |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| Issue relation audit | `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 252` | PASS；0 error，0 warning |

## 覆盖的场景

- 授权 active、reauth_required 和撤销状态的显式 UI。
- Repository 候选、stable numeric repository ID、目标项目选择。
- 新项目与 binding 单事务创建。
- 相同 repository stable ID 重复导入复用已有 project/binding/Tab。
- 首次回填 `completed_streams`、`total_streams`、`pending_streams`、run state 和对象统计。
- `backfilling`、`fresh`、`stale`、`unauthorized`、`error` 的 Tab 与 banner。
- stale/error 的手动 reconcile；unauthorized 的重授权入口。
- 项目/仓库权限拒绝时不返回未授权 Repository，不展示 GitHub-derived内容。
- macOS 与 iOS compact 共享导入 SwiftUI。

## 未运行

- 真实 GitHub App installation/JWT/installation-token exchange。
- 真实用户 OAuth authorization-code exchange、token refresh 和 revoke。
- 真实 GitHub.com Repository listing、rate limit、backfill、stale 和 reconcile soak。
- GHES 3.18 qualification。
- Windows gpui 运行时 UI；本次只验证 shared contract、Rust workspace 和跨平台边界编译。
- iOS physical device；本次使用 iPhone 18 Pro Max simulator。

## 已知边界

- 当前 GitHub import 要求 Kshift administrator；Repository candidate 还会过滤当前用户 GitHub repository permission。
- Webhook relay 未启用；首次回填和 stale 恢复依赖 server polling/reconciliation。
- Demo screenshots 不是 live GitHub E2E 证据；真实 sandbox 项在合并前仍未运行。
