---
slug: /release-notes/2026-12-02-github-import
title: GitHub 导入、Binding 与回填状态
type: reference
status: active
updated: "2026-12-02"
keywords:
  - GitHub
  - Import
  - Repository
  - Binding
  - Backfill
description: 记录 GitHub Repository 选择、项目导入、稳定 binding、首次回填进度和同步恢复路径。
---

# GitHub 导入、Binding 与回填状态

结论：Project Launcher 现在通过真实 server/FFI 链路完成 GitHub authorization 检查、Repository 选择、项目创建或复用、stable binding 和首次回填进度展示。UI 不直接访问 GitHub HTTP。

## 用户可见变化

- GitHub 导入先检查 App connection 和当前用户 authorization，再列出允许访问的 Repository。
- 选择 Repository 后可以创建新项目，或导入到已有项目。
- 同一 Repository 重复导入会复用已有项目、binding 和项目 Tab。
- Project Tab、项目切换器和已有项目列表显示 Repository、GitHub source、backfill/fresh/stale/unauthorized/error 和 pending checkpoint 数量。
- 首次回填显示真实 completed/total streams 和 latest run 统计；不会把 binding accepted 显示为同步完成。
- stale/error 提供立即对账，unauthorized 提供重新授权入口。

## 兼容与限制

- 首版仍只支持 GitHub.com；GHES 保持合同兼容但不是本次发布门禁。
- GitHub 导入入口仅对具备管理员权限的用户开放。
- Webhook relay 没有启用；正确性仍由 outbound polling 和 reconciliation 保证。
- 真实 GitHub App sandbox 的 installation、OAuth、Repository 选择、rate-limit 和 live backfill 若未运行，验收证据会明确标记为“未运行”。
