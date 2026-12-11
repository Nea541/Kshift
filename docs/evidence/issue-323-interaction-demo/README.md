---
slug: /evidence/issue-323-interaction-demo
title: 全局交互 Demo 验收证据
type: evidence
status: active
updated: "2026-12-11"
owner: "@wyz541"
keywords:
  - Interaction Demo
  - Acceptance
  - Screenshot
  - Accessibility
description: 记录 Issue #323 静态交互 Demo 的浏览器 smoke、截图、无障碍语义和未运行边界。
---

# 全局交互 Demo 验收证据

结论：静态 Demo 已在 macOS Chrome 完成多项目切换、正交导航、折叠兜底、团队成员联动、需求/排期双向同步、统一工单流水线状态机、节点属性矩阵、流水线编排、紧凑外围工具栏以及新版需求摘要条验收。桌面 1280×800 / 1440×900、窄屏、640px、390px 与 XXXL 均无文档溢出；主画布约占视口面积 84%–86%。Windows 真机、iPhone 真机、VoiceOver 与 Local App 证据未运行，后续产品交互改动仍需单独补证。

## 证据对象

- Demo：[`docs/design/kshift-interaction-demo.html`](../../design/kshift-interaction-demo.html)
- GitHub Pages 验收入口：<https://nea541.github.io/Kshift/>
- GitHub Pages Demo 直达：<https://nea541.github.io/Kshift/kshift-interaction-demo.html>
- Pages workflow：`.github/workflows/interaction-demo-pages.yml`
- 使用说明：[`docs/design/interaction-demo.md`](../../design/interaction-demo.md)
- SHA-256 清单：[`SHA256SUMS`](SHA256SUMS)
- 浏览器 smoke：[`smoke-results.json`](smoke-results.json)

## 外围工具栏 Before / After

| 视口 | Before | After |
| --- | --- | --- |
| 1280×800 | [`header-before-1280x800.png`](header-before-1280x800.png) | [`header-after-1280x800.png`](header-after-1280x800.png) |
| 1440×900 | [`header-before-1440x900.png`](header-before-1440x900.png) | [`header-after-1440x900.png`](header-after-1440x900.png) |
| 窄屏 900×800 | [`header-before-narrow.png`](header-before-narrow.png) | [`header-after-narrow.png`](header-after-narrow.png) |
| 窄屏 640×800 | 不适用 | [`header-after-narrow-640x800.png`](header-after-narrow-640x800.png) |
| 1280×800 XXXL | 不适用 | [`header-after-xxxl-1280x800.png`](header-after-xxxl-1280x800.png) |
| 流水线画布占位 | 不适用 | [`header-after-pipeline-1280x800.png`](header-after-pipeline-1280x800.png) |

实测外围工具栏（`lab-header` + `scenario-strip`）在所有验收视口均为 47px + 36px = 83px，满足 ≤90px；控件高度为 28px。`device-frame` 在 1280×800 为 1260×700，在 1440×900 为 1368×800，桌面不再被旧 650px `min-height` 挤出无意义空白。

## 需求摘要 Before / After

旧版在内容顶部使用四个等权卡片，数量、图标和标签彼此竞争，并与工具栏结果数重复。新版改为 Finder 式底部状态栏：

- 中间事项区工具栏统一为一行：展示形态、搜索/筛选、低频显示选项和刷新/新建；窗口导航职责不再放入内容工具栏。
- 工作区标题已删除，业务对象身份由左侧选中项表达；segmented control 占据原来的标题位置。
- 结果数、同步时间和 Revision 调试字段均从工具栏移除；Revision 留在侧边栏快照上下文。
- 「新建」固定在 trailing edge，搜索与筛选属于内容工具区，不重复放在两个位置。
- 状态栏左侧显示当前范围总量、完成率进度和百分比。
- 状态栏右侧显示已完成、待评审、受阻三个状态计数。
- 页面只保留业务对象大标题，展示形态由中性 segmented control 表达。
- 普通工具栏图标默认无边框，仅在 hover/focus 时出现系统材质反馈；蓝色只保留给主操作。
- 工作列表采用扁平分隔行，不再嵌套在圆角 KPI 卡片或 dashboard 面板中。
- 摘要不再占据首屏内容高度，需求列表成为主视觉对象。
- 搜索/筛选后总量、进度和三个状态计数同步更新。
- iPhone 预览自动变为上下两部分，并保留安全区。

| Before | After（亮色） | After（深色） |
| --- | --- | --- |
| [`macos-work-list-light.png`](macos-work-list-light.png) | [`macos-work-list-light-after.png`](macos-work-list-light-after.png) | [`macos-work-list-dark-after.png`](macos-work-list-dark-after.png) |

## Apple 密度与控件语法复审

上一版已经删除重复标题并把展示形态放到 leading title 位置，但搜索框、分段控件和主按钮体量过大，筛选仍使用描边文字按钮，刷新和设置使用另一种图标语法，整体仍带有 Web toolbar 感。本轮只收紧密度和统一控件语言，不增加装饰：

- macOS Work List toolbar 高度为 32px；搜索框为 280×30px，使用低对比填充而不是页面中心的大胶囊。
- 列表/看板/日历/表格改为 text-only segmented control；selected segment 使用系统式轻描边，不使用多层胶囊。
- 筛选、刷新和显示选项统一为 28×28px、14px/1.5px stroke 的单色图标；hover / focus 才出现反馈。
- 只有 `新建` 使用 accent-filled primary action，桌面高度 30px。
- iPhone XXXL 下可见控件保持至少 44px 高，工具栏自动分成对象/操作、视图、搜索三行，文档无横向溢出。
- 交互 smoke 验证了看板切换、筛选 popover 打开和搜索过滤。

| macOS 亮色 1440×1000 | macOS 深色 1440×1000 | iPhone XXXL |
| --- | --- | --- |
| [`worklist-toolbar-dense-light-1440x1000.png`](worklist-toolbar-dense-light-1440x1000.png) | [`worklist-toolbar-dense-dark-1440x1000.png`](worklist-toolbar-dense-dark-1440x1000.png) | [`worklist-toolbar-dense-iphone-xxxl.png`](worklist-toolbar-dense-iphone-xxxl.png) |

实测 1180×800 视口：toolbar 32px、搜索 280×30px、secondary icon 28×28px、`新建` 30px；`toolbar-line.scrollWidth === clientWidth`，文档无横向溢出。

## Finder 式窗口框架

上一版把工作区拆成三列 inspector；本轮按 Finder 式窗口框架恢复为左右布局：

- 顶部为满宽 window bar：左侧是 traffic lights 和唯一折叠按钮，中部是项目 Tabs，右侧是窗口动作。
- 主体左侧是完整导航栏：中部为 navigation item content，底部固定 personal profile row。
- 主体右侧是导航项内容：内容工具栏、事项列表和底部 Finder 状态栏。
- 折叠侧栏后 window bar、项目 Tabs 和折叠按钮保持可见，内容区扩展到全宽。
- 不再设置第三列 inspector，也不再有独立的全宽项目 Tabs 行。

| 1440×1000 亮色 | 1440×1000 深色 | 1180×800 |
| --- | --- | --- |
| [`worklist-finder-shell-light-1440x1000.png`](worklist-finder-shell-light-1440x1000.png) | [`worklist-finder-shell-dark-1440x1000.png`](worklist-finder-shell-dark-1440x1000.png) | [`worklist-finder-shell-light-1180x800.png`](worklist-finder-shell-light-1180x800.png) |

| 侧边栏收起 | iPhone XXXL |
| --- | --- |
| [`worklist-finder-shell-collapsed-1440x1000.png`](worklist-finder-shell-collapsed-1440x1000.png) | [`worklist-finder-shell-iphone-xxxl.png`](worklist-finder-shell-iphone-xxxl.png) |

实测：

- 1440×1000：window bar 1366×37px；主体左右 `226 / 1140px`。
- 1180×800：主体左右 `210 / 948px`；无文档横向溢出。
- 收起导航后：`0 / 1366px`，折叠按钮仍固定在 window bar。
- 1440×1000 personal profile row 高约 50px，固定在左侧栏底部；Finder 状态栏位于右侧内容底部。
- 430×900 / iPhone XXXL：侧栏隐藏，移动项目 Tabs 可见，列表占满 392px。
- 全页仅 1 个折叠按钮，父级 `window-leading`；内容工具栏不含折叠按钮。
- 单击 Discussion / Issue / PR 条目继续打开统一流水线。

## 截图

| 场景 | 证据 |
| --- | --- |
| macOS Launch Room 需求工单，亮色（Apple/Finder 布局） | [`macos-work-list-light-after.png`](macos-work-list-light-after.png) |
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

python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 322 --issue 323 --issue 324
PASS — 3 subjects, 0 errors, 0 warnings

gh run watch 48034991955 --repo wyz541/Kshift --exit-status
PASS — 紧凑外围工具栏版本 Interaction demo Pages 部署成功

curl -sSIL https://nea541.github.io/Kshift/
HTTP/2 200

curl -sSIL https://nea541.github.io/Kshift/kshift-interaction-demo.html
HTTP/2 200

curl -sS https://nea541.github.io/Kshift/kshift-interaction-demo.html | rg "min-height: 46px|calc\(100vh - 100px\)"
PASS — 远端 HTML 包含紧凑工具栏规则

Chrome DevTools Protocol（1180×800 / macOS light）
PASS — toolbar 32px；搜索 280×30px；secondary icon 28×28px；view tabs text-only；toolbar/document 均无横向溢出

Chrome DevTools Protocol（430×900 / iPhone XXXL）
PASS — 可见控件最小高度 44px；toolbar/document 均无横向溢出

Chrome DevTools Protocol（Finder 式窗口框架）
PASS — window bar 1366×37px；主体 226/1140px；1180×800 为 210/948px；仅 1 个折叠按钮且固定在 window-leading

Chrome DevTools Protocol（交互）
PASS — 看板 tab、筛选 popover、搜索过滤、单击事项打开流水线、折叠后 window bar 保持且内容扩展到全宽

Chrome 本地交互检查（macOS 亮/暗 + iPhone 深色）
PASS — 紧凑单行摘要无溢出；搜索 “GitHub” 后总量 13→6、完成率 23%→33%、状态计数同步更新
```

浏览器 smoke 逐项结果见 [`smoke-results.json`](smoke-results.json)。其中三个项目 Tab 切换及状态保留、正交导航、折叠兜底、成员联动、待排池拖拽、需求/排期双向可见、15 阶段统一工单流水线、Discussion/Issue/PR 节点定位、节点待办清单、字段数据矩阵、阶段状态、整体流水线编排、Source Reader、工作流未知结果恢复和离线写保护均通过。外围工具栏压缩到 83px，场景入口保持单行横向滚动；1280×800、1440×900、900×800、640×800、390×844，以及 900×800 / 640×800 / 1280×800 XXXL 和 390×844 iPhone XXXL 流水线均无文档溢出。iPhone XXXL 深色流水线中 48 个可见控件最小为 `44×44`，没有低于 `44×44` 的目标。

## 未运行

- Windows 真机 1280×800、150% 缩放。
- iPhone 真机、VoiceOver 和系统 Increase Contrast / Reduce Transparency。
- Local App 中实际存在的 Sidebar 折叠、业务对象切换和需求/排期同事务写入。
- Local App 中的真实交互保存、冲突、Source Reader 和工作流执行。
- 真实 App 窗口和 iPhone / Windows 真机上的外围工具栏尺寸；当前结论仅来自静态 Demo 的浏览器布局。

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
