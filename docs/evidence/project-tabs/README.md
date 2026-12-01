---
slug: /evidence/project-tabs
title: Project Tabs Evidence
type: reference
status: active
updated: "2026-12-01"
keywords:
  - project tabs
  - workspace
  - project switcher
  - GitHub import
description: Issue #226 的 Workspace、项目 Tabs、项目启动器和 GitHub import pending 运行证据。
---

# Project Tabs Evidence

结论：macOS 和 iOS 均使用同一个 `KshiftRootView` / `WorkspaceModel` 结构。每个项目 Tab 持有独立 `AppModel`；同一项目按 `projectID` 去重。Demo 模式已验证 Tab 打开、切换、关闭、恢复、创建自定义项目和 GitHub import pending。GitHub import 没有伪造项目或成功状态。

## 证据范围

- Environment: `KSHIFT_DEMO_MODE=1`，`KSHIFT_RESET_PLANNER_VIEW_STATE=1`。
- macOS: Debug app built with `xcodebuild -scheme Kshift-macOS -derivedDataPath build/DerivedData`.
- iOS: iPhone 18 Pro simulator, iOS 27.0 runtime.
- Data source: `DemoKshiftClient`; this evidence does not claim a live GitHub App connection or backfill.
- Source Reader: not part of #226 and not exercised.

## macOS

### Multiple project tabs

![macOS multiple project tabs](macos-project-tabs.png)

### Project launcher

![macOS project launcher](macos-project-launcher.png)

### GitHub import pending

![macOS GitHub import pending](macos-github-import-pending.png)

The pending message confirms that the UI does not create a project when the GitHub connector is not available.

## iOS

### Multiple project tabs

![iOS multiple project tabs](ios-ui/ios-project-tabs.png)

### GitHub import entry

![iOS GitHub import entry](ios-ui/ios-project-launcher-github.png)

The UI test after the creation flow also verifies that a custom project can be created through the Demo client and opened in a new Tab.

## Automated evidence

Workspace state tests:

```text
swift test --filter WorkspaceModelTests
10 tests passed
```

- Tab-specific view, search, filter, sorting, selection, Peek and scroll-anchor state remain isolated.
- Same-project open focuses an existing Tab.
- Closing a Tab retains the project.
- Workspace tab list and active Tab restore from preferences.
- Deleted/unavailable project restores as an unavailable Tab with recovery actions.
- Custom project creation opens a ready project Tab.
- GitHub import remains pending and does not change project/tab counts.

iOS UI tests:

```text
xcodebuild -scheme Kshift-iOS \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  test -only-testing:Kshift-iOS-PlannerUITests/KshiftProjectTabsUITests
```

Result: 2 tests passed. Screenshot attachments were exported from the `.xcresult` bundle.
