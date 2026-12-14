---
slug: /evidence/issue-350-worklist-toolbar
title: Issue #350 — Work List 工具栏收敛证据
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - macOS
  - Work List
  - Toolbar
  - SwiftUI
  - Accessibility
description: 记录 Issue #350 Work List 右侧工具栏从多个同权动作收敛为筛选、更多与唯一主操作新建的真实 App 验收证据。
---

# Issue #350 — Work List 工具栏收敛证据

## 结论

Work List regular-width toolbar 已从五个同权动作收敛为清晰的三段职责：

- 高频入口：事项范围、筛选。
- 低频入口：一个原生「更多」菜单。
- 唯一 primary action：右侧 `新建`。

刷新、交付链路、项目审计、保存当前视图、分组方式、分组字段、排序、表格列和展开/折叠均移入「更多」，不再与筛选和新建并列占用玻璃胶囊。

## Before / After

| Before（多个同权动作） | After（1180pt） | After（1440pt） |
| --- | --- | --- |
| [Before](before-worklist-toolbar-crop.png) | [After 1180](after-worklist-light-1180x845.png) | [After 1440](after-worklist-light-1440x845.png) |

- [原生「更多」菜单](after-worklist-more-menu-light.png)

## 工具栏职责

| 位置 | 控件 | 职责 |
| --- | --- | --- |
| Leading | 展示形态 segmented control | 切换列表、看板、时间线、表格 |
| 中部 | 搜索 | 当前事项范围搜索 |
| 中部 | 事项范围 | 需求单 / 全部事项 |
| Trailing | 筛选 | 高频过滤 |
| Trailing | 更多 | 交付链路、刷新、审计、保存视图、分组、排序、列配置、展开/折叠 |
| Trailing edge | 新建 | 唯一 primary action |

## 可访问性

真实 Debug App 的 AX audit 结果：

- `audit_passed: true`
- `element_count: 284`
- `interactive_element_count: 27`
- `issue_count: 0`
- `missing_identifiers: []`
- `duplicate_identifiers: []`

已验证 ID：

- `work-list-toolbar`
- `work-list-search`
- `work-list-search-field`
- `work-list-source-scope`
- `work-list-filter`
- `work-list-more`
- `work-list-create-github-item`

「更多」菜单的 AX 树包含交付链路样例、刷新、项目审计、保存当前视图、分组方式、分组字段、排序和展开与折叠。

## 实际命令与结果

```text
swift build --target KshiftUI
PASS

KSHIFT_FFI_PATH=$PWD/.build/ffi/macos/libkshift_ffi.a swift test --filter WorkList
PASS — 15 tests, 0 failures

xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug   -destination 'platform=macOS' -derivedDataPath "$PWD/build/DerivedData" build
BUILD SUCCEEDED

swift scripts/audit-macos-accessibility.swift 16178 accessibility-audit.json <expected IDs>
audit_passed=true, issue_count=0

./scripts/check-r0.sh
PASS

./scripts/check-platform-boundaries.sh
PASS

python3 scripts/check_reverse_coverage.py
PASS — 69 capabilities, 50 RPCs

bash scripts/test-cli-contract.sh
PASS

git diff --check
PASS

python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 350
PASS — 1 subject, 0 errors, 0 warnings
```

## 证据边界

- 本轮截图来自真实 `Kshift-macOS Debug` App，不是静态 HTML。
- 「更多」使用 macOS SwiftUI 原生 `Menu`。
- 当前视觉证据为浅色外观。启动参数 `-AppleInterfaceStyle Dark` 未强制 SwiftUI 进入深色，因此未将旧图误标为深色证据。
- 当前显示环境将窗口高度限制为 845pt；截图文件名记录实际捕获高度，不声称不存在的 800/1000pt 高度。
- 本轮没有修改流水线数据语义，也没有把 UI 本地状态写回 Core。

完整交互结果见 [`interaction-results.json`](interaction-results.json)，尺寸和 SHA-256 见 [`screenshot-metrics.json`](screenshot-metrics.json)，原始 AX 结果见 [`accessibility-audit.json`](accessibility-audit.json)。
