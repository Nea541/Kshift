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

结论：静态 Demo 已在 macOS Chrome 完成多项目切换、正交导航、折叠兜底、团队成员联动、需求/排期双向同步、统一工单流水线状态机、节点属性矩阵和流水线编排、HTML/JavaScript 检查和跨平台布局截图。Windows 真机、iPhone 真机、VoiceOver 与 Local App 证据未运行，后续产品交互改动仍需单独补证。

## 证据对象

- Demo：[`docs/design/kshift-interaction-demo.html`](../../design/kshift-interaction-demo.html)
- GitHub Pages 验收入口：<https://wyz541.github.io/Kshift/>
- GitHub Pages Demo 直达：<https://wyz541.github.io/Kshift/kshift-interaction-demo.html>
- Pages workflow：`.github/workflows/interaction-demo-pages.yml`
- 使用说明：[`docs/design/interaction-demo.md`](../../design/interaction-demo.md)
- SHA-256 清单：[`SHA256SUMS`](SHA256SUMS)
- 浏览器 smoke：[`smoke-results.json`](smoke-results.json)

## 截图

| 场景 | 证据 |
| --- | --- |
| macOS Launch Room 需求工单，亮色 | [`macos-work-list-light.png`](macos-work-list-light.png) |
| macOS Customer Follow-up 项目切换 | [`macos-customer-follow-up.png`](macos-customer-follow-up.png) |
| macOS GitHub 项目中枢切换 | [`macos-github-project-hub.png`](macos-github-project-hub.png) |
| macOS 人员排期负荷矩阵，深色 | [`macos-people-dark.png`](macos-people-dark.png) |
| macOS 人员排期时间轴 | [`macos-people-timeline-light.png`](macos-people-timeline-light.png) |
| macOS 侧边栏折叠 + 顶部对象兜底 | [`macos-sidebar-collapsed-board.png`](macos-sidebar-collapsed-board.png) |
| iPhone 需求工单，XXXL + 深色 | [`iphone-work-list-xxxl-dark.png`](iphone-work-list-xxxl-dark.png) |
| Windows 需求工单看板，大字号 | [`windows-board-large.png`](windows-board-large.png) |
| 工作流 Preview，深色 | [`workflow-preview-dark.png`](workflow-preview-dark.png) |
| 验收清单 | [`acceptance-drawer-light.png`](acceptance-drawer-light.png) |
| 统一工单流水线与节点属性矩阵 | [`pipeline-management-light.png`](pipeline-management-light.png) |
| 整体阶段节点流水线编排 | [`pipeline-editor-light.png`](pipeline-editor-light.png) |
| iPhone 工单流水线，XXXL + 深色 | [`iphone-pipeline-xxxl-dark.png`](iphone-pipeline-xxxl-dark.png) |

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

gh run watch 48025861979 --repo wyz541/Kshift --exit-status
PASS — Interaction demo Pages 部署成功

curl -sSIL https://wyz541.github.io/Kshift/
HTTP/2 200

curl -sSIL https://wyz541.github.io/Kshift/kshift-interaction-demo.html
HTTP/2 200
```

浏览器 smoke 逐项结果见 [`smoke-results.json`](smoke-results.json)。其中三个项目 Tab 切换及状态保留、正交导航、折叠兜底、成员联动、待排池拖拽、需求/排期双向可见、15 阶段统一工单流水线、Discussion/Issue/PR 节点定位、节点待办清单、字段数据矩阵、阶段状态、整体流水线编排、Source Reader、工作流未知结果恢复和离线写保护均通过；iPhone 主界面与流水线界面可见控件没有小于 `44×44` 的触控目标。

## 未运行

- Windows 真机 1280×800、150% 缩放。
- iPhone 真机、VoiceOver 和系统 Increase Contrast / Reduce Transparency。
- Local App 中实际存在的 Sidebar 折叠、业务对象切换和需求/排期同事务写入。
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
