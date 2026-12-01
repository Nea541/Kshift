---
slug: /evidence/windows-schedule-213
title: Windows 人员排期行布局修复证据
type: report
status: review
updated: "2026-12-01"
owner: "@wyz541"
keywords:
  - Windows
  - gpui
  - 人员排期
  - DPI
description: 比较 Issue #213 修复前后的 1280×800 排期窗口，并记录 Windows 测试与缩放限制。
---

# Windows 人员排期行布局修复证据

[Issue #213](https://github.com/wyz541/Kshift/issues/213) · [PR #222](https://github.com/wyz541/Kshift/pull/222) · [UI-WIN-001–005](../../specs/ui.md#21-windows-parity-边界)

原先按任务轨道设定固定行高，没有给左列的姓名、角色和统计留足空间。修复保留轨道要求的最小行高，再让实际文字布局把行撑高；日期列背景随行拉伸。任务分轨、投影、统计计算和 DPI 逻辑不变。

## 同一 fixture 的 Before / After

两次都运行同一只读 [Launch Room fixture](../../../crates/kshift-windows/fixtures/snapshot.json)，`--today 2026-11-25`，Windows checkout 的 fixture SHA-256 相同。环境都是 GitHub 托管 Microsoft Virtual Machine、Windows Server 2025 Datacenter x64（build 26100）、镜像 `win25-vs2026` / `20261123.321.1`、交互式 session 2；不是物理机。使用 `CopyFromScreen` 捕获前台窗口的客户区原图。窗口与屏幕都是 96 DPI / 100%，客户区为 1280×800 DIPs / 1280×800 px。

| | 排期 / 只读编辑器 | Windows CI / 实际 checkout | 排期观察 |
| --- | --- | --- | --- |
| Before | [排期](before/schedule-100pct.png) · [编辑器](before/editor-100pct.png) · [环境](before/environment.json) | [#196 run 46641432716](https://github.com/wyz541/Kshift/actions/runs/46641432716)，`4e825a115ad48d59830d6e705ed9c59a5ba7146d` | Ava Wong 和「未分配」的行高各 72 px，分隔线穿过统计文字。 |
| After | [排期](after/schedule-100pct.png) · [编辑器](after/editor-100pct.png) · [环境](after/environment.json) | [#213 run 46649347696](https://github.com/wyz541/Kshift/actions/runs/46649347696)，`16d4a36844e8c0144d28cf7cad62d242648b1383` | 两处单轨行高变为 93 px，统计完整且位于各自行内；两处多轨行仍各 100 px。打开只读编辑器后，后台排期也不再压线。 |

## 自动化与限制

- `windows-x86_64` 通过：25 个 planner、10 个 FFI、7 个 gpui 测试；格式检查、Clippy、Release build、窗口和 TLS 保存/冲突检查均通过。新回归测试使用 GPUI 的实际布局框，在 1280×800 的测试窗口比较姓名、角色和统计与行底边、下一行的位置，覆盖同 fixture 的单轨、多轨、未分配，并额外插入含换行姓名的空轨成员。
- Before 来自 [#196 原始归档](https://github.com/wyz541/Kshift/tree/aee9904cde344a92cf3f533acc595f24bd696f47/docs/evidence/windows-views/2026-12-01-github-windows-vm)，归档文件的 7 个哈希均与其清单相同。After 来自 [原始 Windows CI artifact](https://github.com/wyz541/Kshift/actions/runs/46649347696/artifacts/15490735629)，7 个哈希均与 runner 清单相同。可在两目录各运行 `tr -d '\r' < SHA256SUMS | shasum -a 256 -c -` 复核。
- **150% / 144 DPI 未运行**：尝试切换时，VM 没有可用的 1936×1216 或更大显示模式，且系统设置未暴露可操作的缩放选项。未连接 Windows 11 物理机。`UI-WIN-005` 的 150% 证据仍待补齐；这不是合并后的 UX 终态验收。
