---
slug: /evidence/issue-323-interaction-demo
title: 全局交互 Demo 验收证据
type: evidence
status: active
updated: "2026-12-08"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - Acceptance
  - Screenshot
  - Accessibility
description: 记录 Issue #323 静态交互 Demo 的浏览器 smoke、截图、无障碍语义和未运行边界。
---

# 全局交互 Demo 验收证据

结论：静态 Demo 已在 macOS Chrome 完成主要交互 smoke、HTML/JavaScript 检查、可访问名称检查和跨平台布局截图。Windows 真机、iPhone 真机、VoiceOver 与 Local App 证据未运行，后续产品交互改动仍需单独补证。

## 证据对象

- Demo：[`docs/design/kshift-interaction-demo.html`](../../design/kshift-interaction-demo.html)
- 使用说明：[`docs/design/interaction-demo.md`](../../design/interaction-demo.md)
- SHA-256 清单：[`SHA256SUMS`](SHA256SUMS)
- 浏览器 smoke：[`smoke-results.json`](smoke-results.json)

## 截图

| 场景 | 证据 |
| --- | --- |
| macOS 工作列表，亮色 | [`macos-work-list-light.png`](macos-work-list-light.png) |
| macOS 人员排期，深色 | [`macos-people-dark.png`](macos-people-dark.png) |
| iPhone 工作列表，XXXL + 深色 | [`iphone-work-list-xxxl-dark.png`](iphone-work-list-xxxl-dark.png) |
| Windows 看板，大字号 | [`windows-board-large.png`](windows-board-large.png) |
| 工作流 Preview，深色 | [`workflow-preview-dark.png`](workflow-preview-dark.png) |
| 验收清单 | [`acceptance-drawer-light.png`](acceptance-drawer-light.png) |

本 Task 新增持久化 Demo。Before 状态为仓库中没有统一的交互验收参照物；After 状态为上表截图。

## 实际命令与结果

```text
./scripts/check-r0.sh
PASS — R0 checks passed

Python HTMLParser
PASS — html_parse=PASS

node --check /tmp/kshift-interaction-demo.js
PASS — javascript_syntax=PASS

python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 322 --issue 323 --issue 324
PASS — 3 subjects, 0 errors, 0 warnings
```

浏览器 smoke 逐项结果见 [`smoke-results.json`](smoke-results.json)。其中主要交互均返回 `true`，iPhone 预览可见控件没有小于 `44×44` 的触控目标。

## 未运行

- Windows 真机 1280×800、150% 缩放。
- iPhone 真机、VoiceOver 和系统 Increase Contrast / Reduce Transparency。
- Local App 中的真实交互保存、冲突、Source Reader 和工作流执行。

这些未运行项不能用静态 Demo 替代。产品交互实现 PR 必须提供对应 Before/After、Local App 测试和真机证据。

## 复现截图

```bash
python3 -m http.server 8766 --bind 127.0.0.1
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --headless=new \
  --disable-gpu \
  --hide-scrollbars \
  --window-size=1440,1000 \
  --screenshot=/tmp/kshift-demo.png \
  "http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html?view=workList"
```

系统状态、浏览器版本、实际检查与未运行原因记录在 `smoke-results.json`。
