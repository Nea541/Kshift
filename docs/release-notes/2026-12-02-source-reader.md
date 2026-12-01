---
slug: /release-notes/2026-12-02-source-reader
title: Source Reader 原文窗口
type: reference
status: active
updated: "2026-12-02"
keywords:
  - Source Reader
  - GitHub
  - macOS
  - iOS
  - 原文
description: 记录 GitHub 原文 Source Reader 的独立多窗口、compact sheet、freshness 和 Kshift context 边界。
---

# Source Reader 原文窗口

结论：Kshift 现在可以打开独立的 GitHub 原文窗口，同时保留项目上下文。macOS 支持多个 modeless window，iOS compact 使用 full-screen sheet。

## 用户可见变化

- WorkItemPeek 的“打开 GitHub 原文”通过稳定的 `KshiftOpenSourceRequest` 环境 callback 移交给 Source Reader；原文不在 Peek 中重写。
- macOS 同一 source 默认聚焦已有窗口，`⌘⇧O` 显式复制第二个窗口。
- 不同项目、不同 Issue/PR/Discussion 可同时打开。
- 原文 body 和 comments 保持 GitHub provider order；comments 支持分页。
- Kshift 项目、binding、permission、freshness 和同步时间位于独立 context 区域。
- stale、unauthorized、deleted 和 error 不会伪装成 fresh。

## 兼容与限制

- 首版只支持通过 `kshift-ffi` 读取 #228 的 `GetGitHubSourceDocument` projection，不增加 GitHub HTTP 客户端。
- v1 只读；评论、编辑和 Merge 不在 Source Reader 中提供。
- typed 附件模型尚未进入 GitHub source response；原文 Markdown 内的链接保持可查看，不能把缺失附件声称已完整加载。
- iOS 关闭 full-screen sheet 后恢复进入前项目上下文，不跳转项目 Tab。
