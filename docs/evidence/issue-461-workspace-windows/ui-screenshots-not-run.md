---
slug: /evidence/issue-461-workspace-windows/ui-screenshots-not-run
title: Issue #461 — Windows UI 截图与 AX 未运行说明
type: evidence
status: review
updated: "2026-12-18"
owner: "@wyz541"
keywords:
  - Windows
  - Screenshot
  - Accessibility
  - Evidence
description: 说明 Issue #461 在 macOS 主机上未运行真实 Windows 桌面截图与 UIA 审计的原因和替代证据。
---

# Issue #461 — Windows UI 截图与 AX 未运行说明

本交付运行在 macOS 主机上。`kshift-windows-gpui` 是原生 Windows Preview 客户端，当前环境无法启动 Windows 桌面窗口，因此：

- 未生成 Before/After 截图；
- 未生成 1280×800 或 150% 缩放截图；
- 未运行 Windows Narrator / UIA 审计；
- 未把程序化语义清单伪报为真实 UIA 树。

已运行的替代证据：

- `cargo test --bin kshift-windows-gpui`：47 passed；
- `cargo xwin check --target x86_64-pc-windows-msvc --all-targets`：通过；
- `cargo check -p kshift-windows --target x86_64-pc-windows-msvc`：通过；
- `workspace_palette_meets_text_and_signal_contrast`：文本和信号色对比度断言通过；
- `workspace_interaction_tests` 对 `accessibility::snapshot()` 的唯一 `id/role/label/value` 校验通过。

真实 Windows 桌面截图和 UIA 验收仍需在 Windows runner/真机上补充；不得用本文件替代真实截图。
