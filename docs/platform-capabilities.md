---
slug: /platform-capabilities
title: Kshift 平台系统能力分类
type: reference
status: active
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - platform capability
  - UI exception
  - Settings
  - Update
  - Authentication
  - shell handoff
  - debug harness
description: 说明 Kshift 平台系统行为、本地偏好、未来能力、Windows 缺口和受控 UI-only 例外的分类与机器校验方式。
---

# Kshift 平台系统能力分类

> 结论：`capabilities/platform-capabilities.v1.json` 是平台系统、本地偏好、未来能力和明确 `not_applicable` 的分类清单。它不替代业务 capability catalog；业务写入仍只能经过 Core Runtime。可见的 UI-only 例外继续由 `capabilities/ui-exceptions.v1.json` 管理。

## 1. 文件与职责

| 文件 | 职责 |
| --- | --- |
| [`platform-capabilities.v1.json`](../capabilities/platform-capabilities.v1.json) | 平台系统、本地偏好、未来能力、Windows 缺口、local utility 和 debug/evidence harness 分类 |
| [`platform-capabilities.schema.json`](../schemas/platform-capabilities.schema.json) | 分类 manifest 的 JSON Schema Draft 2019-09 |
| [`ui-exceptions.v1.json`](../capabilities/ui-exceptions.v1.json) | 可见 UI-only 例外的 path-scoped 登记 |
| [`ui-exceptions.schema.json`](../schemas/ui-exceptions.schema.json) | 例外字段、owner、业务状态禁止和 review date 合同 |

平台分类 manifest 不进入 `capabilities/catalog.v1.json`；reverse coverage gate 把它作为平台表面 authority 纳入统一清零检查。

## 2. 分类规则

| 分类 | 含义 | 是否允许 UI 例外 | 是否允许业务写入 |
| --- | --- | --- | --- |
| `platform_system` | 操作系统、安装器、浏览器、打印、分享或系统设置 handoff | 是，且 `contains_business_state=false` | 否 |
| `local_preference` | 设备本地布局、筛选、视图或 settings 状态 | 是，且不得复制权限、冲突、幂等或状态机 | 否 |
| `future_capability` | 已识别但尚未实现的产品能力 | 否；不得用例外替代未实现能力 | 未实现 |
| `not_applicable` | 当前平台没有该产品 surface | 否；必须写明目标 Issue 或后续 Task | 否 |

`adapter_utilities` 单独登记 token update/clear、session bootstrap 等 transport/session 行为。它们是 `local_utility`，不是业务 capability，也不是产品 UI surface。

## 3. 当前分类矩阵

### 3.1 App Update 与平台 handoff

| Surface | 分类 | 当前实现 |
| --- | --- | --- |
| Update auto-check、download、SHA-256 verify、state machine | `platform_system` | `KshiftUpdateController`、`KshiftUpdateService`、`KshiftAppSettingsView`、AppKit/UIKit `fetchReleaseResource` |
| macOS self-install / rollback、Installer / App Store handoff | `platform_system` | `KshiftUpdateController`、AppKit/UIKit `installUpdate` |
| Release notes URL | `platform_system` | `KshiftAppSettingsView` + platform `openExternalURL` |
| System accessibility settings | `platform_system` | `KshiftAppSettingsView` + `AppModel.openAccessibilitySettings` |
| GitHub authorization / result URL | `platform_system` | `GitHubImportFlowView`、`GitHubWriteViews` + platform `openExternalURL` |
| Source Reader original URL | `platform_system` | `SourceReaderViews` + platform `openExternalURL` |
| Report print / image export | `platform_system` | `KshiftPlanDepthFeatureView`、`KshiftReportExporter`、AppKit/UIKit print/save/share |

这些行为可以有网络、文件或系统 UI 副作用，但副作用属于平台生命周期或用户主动系统 handoff，不改变 Kshift project/task 业务状态。

### 3.2 本地 settings / preferences

| Surface | 分类 | 当前实现 |
| --- | --- | --- |
| Schedule density、person/date column width | `local_preference` | `ScheduleLayoutSettingsSection`、`PlannerViewPreferencesStore` |
| Planner view mode、scroll anchor、selection、peek | `local_preference` | `PlannerViewPreferences` / `PlannerViewPreferencesStore` |
| Work List filter、saved view、layout、selection | `local_preference` | `WorkListFilterPopover`、`WorkListPreferencesStore` |
| Windows schedule geometry and view preferences | `local_preference` | `kshift-windows` schedule/view preference modules |

这些设置只影响 presentation、selection 和 navigation。它们不得实现项目权限、任务状态机、冲突处理或幂等规则。

### 3.3 Auth / session

| 行为 | 分类 | 状态 |
| --- | --- | --- |
| `KSHIFT_TOKEN` / endpoint / CA launch bootstrap | `local_utility` | 已实现；由受控启动环境注入 |
| `updateToken` | `local_utility` | FFI client 内存 token 更新；不是产品 capability |
| `clearToken` | `local_utility` | FFI client 内存 token 清理；不是产品 capability |
| `KSHIFT_CLIENT_TOKEN` storage、Keychain、interactive login/logout | `future_capability` | 未实现；不得伪造 UI mapping 或 capability |

当前 macOS/iOS/Windows 没有用户可见登录、登出或凭证管理界面。环境 token 注入只是启动方式，不是秘密保管库，也不是交互式认证。

### 3.4 Windows 缺口

以下 Windows surface 目前记录为 `not_applicable`，不伪造 UI mapping：

- project list / switch / create：目标 #244。
- task create / delete / batch status：目标 #244。
- GitHub import / Work List / Source Reader：目标 #246。
- Plan Depth / report / prediction / linked reschedule：目标 #245。
- Settings / update / installer handoff：后续 Windows UI parity Task。
- interactive auth / session UI：后续 authentication Research/Task。

Windows 已有的 task detail、task update、reassign、local search 和 view preferences 仍按现有能力与例外登记；`not_applicable` 不表示这些已有 surface 被删除。

## 4. Debug / evidence harness

以下路径不属于 product UI capability：

- `Sources/KshiftUI/P0E2EProbe.swift`：DEBUG P0 evidence probe。
- `Apps/KshiftMacOS/MacReleaseEvidence.swift`：macOS release screenshot/metrics harness。
- `Apps/KshiftIOS/KshiftIOSLiveP0Harness.swift`：DEBUG live P0 harness。
- `Apps/KshiftIOSUITests/KshiftPlanDepthUITests.swift`：XCUITest evidence driver。

它们登记在 `excluded_product_surfaces`，其路径不得出现在平台 product item、UI exception 或业务 UI mapping 中。

## 5. UI-only 例外

`capabilities/ui-exceptions.v1.json` 只登记可见的纯 presentation、local preference 或 platform-system surface。每个例外必须包含：

- `platform` 和存在的 `surface` 路径。
- `kind`：`ephemeral`、`local_preference` 或 `platform_system`。
- `reason`、`owner`、替代 `verification`。
- `contains_business_state: false`。
- 不超过 `updated + 180 days` 的 `review_by`。

例外文件不得包含 `URLSession`、`KshiftClient`、数据库、FFI command、`UserDefaults`、文件持久化或业务 command helper。`KshiftAppSettingsView` 可以登记 app update、release notes、accessibility 和 local layout 的可见例外；实际网络/安装器实现留在平台 adapter，并由平台分类 manifest 记录。

## 6. 检查

当前检查已接入 R0、Ops CI 和 platform boundary gate：

```sh
python3 scripts/check_platform_capabilities.py --today 2026-12-02
python3 scripts/test_check_platform_capabilities.py -v
npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/platform-capabilities.schema.json \
  -d capabilities/platform-capabilities.v1.json
```

检查内容：

- 分类 manifest 和例外 JSON 可解析。
- 每项有 owner、reason、verification 和未过期 review date。
- `platform_system` / `local_preference` 必须有匹配的 UI exception。
- `future_capability` / `not_applicable` 不得携带 exception ID。
- `not_applicable` 必须有后续目标，不能伪造 mapping。
- 例外和 product UI surface 不得包含业务 helper、网络或持久化 marker。
- adapter utility 必须是 `product_surface=false`。
- debug/evidence harness 不得被复用为 product surface。
- `ui-exceptions` 的 kind 与平台分类一致。

## 7. 变更和回滚

改变平台分类、例外语义或更新/认证边界时，先建立 Research 或 Task Issue，并按 `KS-UI` 更新本文件、manifest、schema 和 checker。回滚使用 Git 中上一版分类和例外；不得把已有业务状态机移入新的 UI-only 例外。
