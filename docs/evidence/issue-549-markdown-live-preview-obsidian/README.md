---
slug: /evidence/issue-549-markdown-live-preview-obsidian
title: Issue #549 — Obsidian 式 Markdown Live Preview 写作逻辑
type: evidence
status: review
updated: "2026-12-23"
owner: "@wyz541"
keywords:
  - Markdown
  - Live Preview
  - Obsidian
  - TODO
  - SwiftUI
  - Apple HIG
description: 记录 Markdown Live Preview 即时渲染、非活动 TODO checkbox、活动行原始语法、列表续行/退出、撤消重做及测试证据。
---

# Issue #549 — Obsidian 式 Markdown Live Preview 写作逻辑

## 结论

Markdown 描述编辑器已从"延迟重绘 + 原始标记常驻"迭代为接近 Obsidian Live Preview 的写作体验：

- 文本/selection 变化后按一帧刷新，不再使用 250ms 延迟。
- 非活动无序/有序 TODO 行直接呈现 `☐ / ☑` checkbox 与完成态删除线，并隐藏原始前缀。
- 光标进入当前行时显露原始 `- [ ]` / `1. [ ]` 语法，离开后恢复 rendered 状态。
- Return 按当前缩进续写 bullet / numbered / todo / ordered todo / quote；有序编号递增；空项按 Return 退出列表；Backspace 在空项或内容边界移除完整前缀。
- 工具栏在空文档、空行或选区上生成合法 Markdown，不再出现截图中的 `- []` 与孤立空行。
- 字符集合不变时仅更新 AttributedString attributes；`Cmd+Z` / `Shift+Cmd+Z` 恢复 source 与 selection，并且不劫持标题字段的原生撤销。
- Markdown source 仍是唯一持久化真相，不新增协议、Schema、FFI 或数据库字段。

## Before / After

| 状态 | 结果 | 证据 |
| --- | --- | --- |
| Before | 空有序待办换行后留下原始 `- []` 与空行，非活动 TODO 不渲染 checkbox | [legacy-empty-ordered-todo.png](before/legacy-empty-ordered-todo.png)（用户提供） |
| After：活动行与 rendered 行 | 标题与 `☐ / ☑` 即时呈现；活动行显露原始 `1. [ ]` | [active-raw-markers.png](after/real-app/active-raw-markers.png) |
| After：Return 续写 | 末尾按 Return 自动生成递增的 `2. [ ] ` | [enter-continue-ordered-todo.png](after/real-app/enter-continue-ordered-todo.png) |
| After：空项退出 | 再按 Return 后完全退出列表，无 `- []` 或孤立空行 | [empty-item-exit.png](after/real-app/empty-item-exit.png) |
| After：保存重开 | 72 字符 Markdown 原文与 rendered TODO 状态保持一致 | [reopened-rendered.png](after/real-app/reopened-rendered.png) |
| Light / Dark / Accessibility 3 | 详情编辑器完整呈现 heading、无序/有序 TODO、checked 删除线与 quote | [fixture](after/fixture/) |

## 真实 App 走查

环境：最终 macOS Debug App（`Kshift Dev`，bundled `DemoKshiftClient`，项目日期固定）。

1. 在 `Done item` 描述中粘贴 `# Launch`、`- [ ] Confirm stage`、`- [x] Finish rehearsal`、`1. [ ] Review brief`。标题即时增大，前两条非活动 TODO 显示 `☐ / ☑`，最后一行因 caret 在其中而显示原始 `1. [ ]`。
2. 在最后一行按 Return：生成 `2. [ ] ` 并将 caret 放入新项；上一行转为 `1. ☐ Review brief`；字符数 `71 → 79`。
3. 在空 `2. [ ] ` 上再按 Return：移除整个列表前缀，只保留一个空段落换行；字符数 `72`，没有 `- []` 残留。
4. 清空描述后点击工具栏：`待办事项` 生成 `- [ ] `，`有序待办` 生成 `1. [ ] `；再次 Return/Backspace 均回到空文档。
5. 保存并重新打开：revision 8 → 9，描述仍为 72 字符，rendered checkbox 与 heading 状态不变。
6. 撤销/重做：Live Preview 中键入 `hello`（5 字符）→ `Cmd+Z`（1 字符）→ `Shift+Cmd+Z`（5 字符）；标题字段仍保留原生 `Cmd+Z`，没有被 Markdown shortcut 劫持。

## 实现要点

- 新增 `MarkdownLivePreviewEditing.swift`：共享列表上下文解析、Return 续行/退出、软键盘换行/退格 fallback、`MarkdownEditHistory` source+selection 快照。
- `MarkdownLivePreviewDocument` / `MarkdownLivePreviewStyler`：非活动 TODO 以 `☐ / ☑` 替换 bracket，前缀以透明/极小字体隐藏；`MarkdownLivePreviewDisplayText.source(from:)` 只还原合法任务前缀，正常段落中的 `☐` 字符保持原样。
- `MarkdownEditorView`：`onKeyPress(.down)` 处理 Return/Delete，`Task.yield()` 单帧刷新，`applyPresentation` 在字符不变时仅更新 attributes；仅当 Live Preview 聚焦时注册隐藏撤销/重做快捷键，避免影响标题等原生字段。
- `TaskEditor` 保存仍走 `description_markdown` 权威字段；`ProjectNaturalDateTests` 验证 TODO、有序 TODO 与 quote 的 verbatim source round-trip。

## 检查与证据

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test` | PASS；FFI 5、Core 346（17 skipped）、Adapter 11、Swift Testing 7 |
| `MarkdownEditorTests` / `ToolbarCompositionTests` | PASS；30 / 33 |
| `TaskEditorPriorityLayoutVisualTests` | PASS；16 PNG，新增 Light / Dark / Accessibility 3 Markdown 夹具 |
| `make mac-build` | PASS — `** BUILD SUCCEEDED **` |
| iOS Simulator Debug build | PASS — `** BUILD SUCCEEDED **` |
| External AX audit | PASS — 399 elements / 85 interactive / 0 issues / 0 duplicates / 0 missing |
| R0 / Spec / Docs / Catalog / UI boundaries / Reverse coverage / CLI contract / issue relations / `git diff --check` | PASS |

命令记录：[commands/](commands/)。AX JSON：[markdown-live-preview.json](ax/markdown-live-preview.json)。

## 未覆盖与边界

- macOS 真实 App 已走查键盘撤销/重做、列表续行/退出、空项 Backspace、工具栏插入和保存重开；物理 iPhone / iPad 的中文输入法 marked text 与屏幕键盘组合输入未在真机执行。
- 软件键盘 newline / backspace fallback 已由纯引擎单测覆盖，但不等价于 iOS 真机 IME 验收。
- Windows 仍保持既有纯文本 Markdown 边界；Obsidian 插件体系、双链、Canvas、远程图片嵌入与 CRDT 不在本 Task 范围。
- 实时预览的 marker 隐藏仍通过 AttributedString 呈现层完成，不引入第三方编辑器依赖；后续若需要像素级 Obsidian CodeMirror 交互，可在独立 adapter 任务中升级平台文本引擎。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-549-markdown-live-preview-obsidian`
- Branch：`issue/549-markdown-live-preview-obsidian`
- Issue：#549（Feature #415 子 Issue）
- Decision：#415
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
