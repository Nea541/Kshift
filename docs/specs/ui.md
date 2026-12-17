---
slug: /specs/ui
title: KS-UI Kshift 界面与无障碍规范
type: standard
status: active
updated: "2026-12-16"
owner: "@wyz541"
keywords:
  - SwiftUI
  - gpui
  - Windows
  - Liquid Glass
  - 无障碍
  - 平台边界
  - capability
  - Workspace
description: 定义 Kshift 的平台范围、共享 SwiftUI、Workspace 项目 Tabs、Windows gpui、capability 边界、人员排期、Liquid Glass、无障碍和唯一规划入口。
---

# KS-UI Kshift 界面与无障碍规范

> 结论：macOS 和 iOS 共享一套 SwiftUI。Windows 使用 Rust 和 gpui。平台差异只进入 adapter。`KshiftRootView` 是唯一 Workspace 入口；每个项目 Tab 通过独立项目会话隔离规划和阅读状态。

## 1. 适用范围

本 Spec 约束平台范围、共享 UI、平台 adapter、Liquid Glass、无障碍、性能、唯一日计划入口和 UI 验收门禁。

任务语义见 [KS-DOMAIN](domain.md)。GitHub 数据、权限和 freshness 语义见 [KS-INT](integration.md)。FFI 边界见 [KS-ARCH](architecture.md)。

## 2. 平台矩阵

| 项目 | 决策 |
| --- | --- |
| 最低系统 | macOS 26.0、iOS 26.0、Windows 11（x86_64） |
| 共享 UI | macOS 和 iOS 共享 SwiftUI feature slices、components、styles、presentation mapping |
| macOS 适配 | AppKit adapter |
| iOS 适配 | UIKit adapter；只处理系统集成 |
| Windows UI | Rust + gpui。独立视图层。不复用 SwiftUI 类型。 |
| Windows 适配 | DPI、字体、键盘、窗口 chrome 和文件对话框 |
| 业务状态 | Rust client 提供的 immutable snapshot 或 event |
| 视觉核心 | macOS 和 iOS 使用 Apple 原生 Liquid Glass。Windows 使用高对比内容底板。 |

客户端平台为 macOS、iOS 和 Windows。首版允许 GitHub repository import，但不提供其他外部平台导入或通用 Connector 市场。Web 和 Android 不进入首版。Windows 首版只进入 Preview 通道。

## 2.1 Windows parity 边界

Windows 与 macOS 对齐的范围如下。

- `UI-WIN-001`：Windows 必须对齐 macOS 的信息架构、布局层级、状态色、优先级色和交互结果。
- `UI-WIN-002`：Windows 禁止自绘 Liquid Glass，也禁止用渐变或模糊模拟玻璃。内容区使用纯色高对比底板。
- `UI-WIN-003`：Windows 和 macOS 必须使用同一任务语义和同一 FFI JSON 投影。禁止在 Windows 复制业务校验。
  Windows 任务编辑器保存时只提交已修改字段。冲突后刷新以草稿基线为参照：未编辑字段采用服务端最新值，互不重叠的编辑保留并使用最新 project revision 和 task version 重试；同一字段有不同的并发值时保留草稿、标明冲突并阻止重试。 负责人按 [KS-DOMAIN](domain.md#3-任务与负责人) 的集合语义比较，合法计划日期按自然日期比较；非法或空的计划日期仍由共享合同校验。
- `UI-WIN-004`：允许的差异只包括窗口 chrome、菜单、文件对话框、DPI 缩放和字体回退。
- `UI-WIN-005`：Windows 验收必须包含 1280×800 布局和 150% 缩放截图。未运行项必须标明未运行。

人员排期周视图使用 Gregorian 日历与项目时区（无有效时区时为 UTC）。首日取客户端启动时系统用户的有效地区首日偏好（含系统覆盖；无法读取时回退周一），而不是固定某个地区或由界面语言推断。同一首日、时区和选中自然日必须产生相同的七天范围；上一周/下一周将选中自然日平移七天，任务按与该周重叠的自然日显示。夏令时造成项目午夜不存在时，以该日的首个有效时刻表示该自然日；日期列、任务索引和跨周计数不得因小时偏移而遗漏自然日。

Board、Calendar、Table 的任务状态提示对齐 macOS 语义：受阻用琥珀/橙色，已完成用绿色，并保留文字或状态符号；P2 优先级仍为蓝色。人员排期状态徽章继续使用 `UI-PPL-017` 的独立色板；错误/冲突颜色不按任务状态色处理。

Windows 表格行聚焦时，`↑` / `↓` 按当前排序和筛选结果移动到相邻可见行，到首尾不循环；若滚轮已把聚焦行移出视区，在首行按 `↑` 或末行按 `↓` 会滚回该行，焦点不变；方向键或 `Tab` / `Shift+Tab` 移动行焦点时，目标行滚入视区；排序或刷新移动同一个已聚焦任务时，重新显示该行。`Enter` 打开当前行的任务。搜索框（含 IME）和编辑器保留各自的键盘行为。

## 3. 共享 SwiftUI 与平台边界

下图展示共享 UI 与平台 adapter 的边界。

```mermaid
flowchart TB
  MAC["macOS App"] --> SH["Shared SwiftUI"]
  IOS["iOS App"] --> SH
  SH --> AK["AppKit Adapter"]
  SH --> UK["UIKit Adapter"]
  SH --> FFI["kshift-ffi"]
```

- `UI-REU-001`：macOS 和 iOS 的 P0 页面必须来自同一 SwiftUI 实现。
- `UI-REU-002`：页面、状态机、校验、数据映射和导航不得复制到平台 target。
- `UI-REU-003`：AppKit 只处理 macOS 特有能力，例如窗口、菜单、键盘命令、拖放和系统面板。
- `UI-REU-004`：UIKit 只包装 UIKit-only controller 或 iOS 特有能力。
- `UI-REU-005`：SwiftUI 或系统组件已覆盖需求时，禁止新增 AppKit 或 UIKit 实现。
- `UI-REU-006`：`#if os(...)` 只允许出现在 app entry、capability adapter 和 platform style resolver。
- `UI-REU-007`：两端可以自适应窗口尺寸。行为、验收语义和业务状态必须一致。

## 3.1 Capability 边界

- `UI-CAP-001`：UI 只能调用 `capabilities/catalog.v1.json` 中 `exposure.ui` 为 `active` 或 `derived` 的 capability id。
- `UI-CAP-002`：macOS、iOS 和 Windows 的实际 UI surface 必须登记在 `capabilities/ui-map.v1.json`，并通过 `./scripts/check-platform-boundaries.sh`。Platform 固定为 `shared-swiftui`（macOS/iOS）和 `windows-gpui`（Windows）。
- `UI-CAP-003`：SwiftUI 和 Windows gpui 不得直接依赖 `kshift-client`、gRPC、HTTP、PostgreSQL、`tonic` 或 `sqlx`。业务写入只通过 `kshift-ffi` typed command。
- `UI-CAP-004`：从已加载 snapshot 派生的搜索、详情、排序和筛选可以作为 `derived` projection 映射，但不得复制服务端权限、冲突、幂等或状态机。
- `UI-CAP-005`：新增或改变 UI command surface 时，PR 必须先由 catalog owner 登记 capability，再同步更新 UI mapping、跨适配器测试和适用的 CLI 证据；未登记 command 不得用 UI-only 例外绕过。
- `UI-CAP-006`：纯呈现、临时选择、布局和平台系统行为可以登记为 UI-only 例外；例外必须仅出现在 `capabilities/ui-exceptions.v1.json`，且 `contains_business_state=false`。
- `UI-CAP-007`：UI-only 例外必须有 platform、surface、kind、reason、owner、替代验收和不超过 180 天的 `review_by`。路径越界、过期、承载业务状态或包含 network/persistence marker 时，边界检查必须失败。
- `UI-CAP-008`：mapping 的 source 和 marker 必须可被机器验证；只有说明文字、没有实际 UI source 的映射无效。
- `UI-CAP-009`：UI 视觉不是 capability 合同。纯视觉调整不需要新增业务 capability，但必须声明无 capability 变化并运行现有边界检查。
- `UI-CAP-010`：UI mapping 与 catalog 必须双向一致；UI-active capability 缺 mapping，或 mapping 指向非 UI-active capability，均必须失败。
- `UI-CAP-011`：每个 platform 必须声明非空适用 import/source/module/Cargo 依赖策略，并保留固定核心 token；SwiftUI `TaskCommand` / `CommandEnvelope` 的真实 command call site 必须映射，未登记 command 必须失败。
- `UI-CAP-012`：Windows mapping 的 source 必须在 `crates/kshift-windows-gpui/**` 且 marker 指向实际 gpui 调用点，不得只映射 `kshift-windows` 中的 helper。
- `UI-CAP-013`：写能力 mapping 必须用 `adapter_evidence` 同时固定 shared Swift client (`Sources/KshiftCore/RustClient.swift`) 与 `crates/kshift-ffi/src/command.rs`；Rust `kshift-client` crate 不得被 SwiftUI 直接依赖。
- `UI-CAP-014`：move/reassign 等 Swift presentation command 必须分别匹配 RustClient 的对应 adapter branch，不能复用一个泛化的 `update` marker。
- `UI-CAP-015`：平台系统行为、本地偏好、未来能力和明确不适用项必须登记在 `capabilities/platform-capabilities.v1.json`；该文件只做分类，不是业务 capability catalog。
- `UI-CAP-016`：App Update、release notes、系统无障碍设置、installer/browser handoff、print/export 和 Settings 页面只能作为 `platform_system` 或 `local_preference` 处理；不得借此新增业务状态或绕过 Core Runtime。
- `UI-CAP-017`：`updateToken`、`clearToken` 和 launch-environment session bootstrap 是 `local_utility`；交互式登录、登出、凭证管理和 Keychain 会话仍是未实现的 future capability。
- `UI-CAP-018`：Windows 当前缺失的项目切换、task command、GitHub、Plan 和 Settings/Update surface 必须在平台 manifest 中标记为 `not_applicable` 并指向后续 Issue，不得伪造 `ui-map.v1.json` entry。
- `UI-CAP-019`：debug/evidence harness 不进入 product UI capability；其路径必须登记在平台 manifest 的 `excluded_product_surfaces`，且不得与 UI mapping 或 UI exception 重叠。

## 4. Workspace 与唯一规划 UI

- macOS 和 iOS app 只组合 `KshiftRootView`。
- `WorkspaceModel` 是 `KshiftRootView` 的 Workspace 状态模型；每个 `ProjectTabSession` 持有一个独立 `AppModel`。
- 禁止恢复 `KshiftDayPlanFeatureView` 或其专用模型、组件、映射和测试。
- `KshiftPresentation` 的平台 capability 类型保持可用。
- `KshiftFFI` 的 Rust C ABI wrapper 保持可用。
- 原型源码只从 Git 提交 `84a8d1d` 追溯。
- 后续需要拆分 `KshiftRootView` 时，创建内部 feature slice。禁止恢复第二套 app 入口。
- `UI-EDIT-001`：Click a schedule task bar, board task card or compact task row, or a table task title to open an anchored quick-edit Popover. Task-card and table-row edit menu actions use the same Popover. Quick edit does not set root `editorDraft` or open the task-detail Sheet. Use the explicit details menu action to open the full task-detail Sheet. New-task and quick-edit Popovers share the compact HIG grouped form: title and Markdown description first, followed by priority/status, assignee/schedule, and tags. Keep Cancel and Save in the fixed footer without a task-version label.

### 4.1 Workspace 项目 Tab

- `UI-WS-001`：`KshiftRootView` 必须渲染项目级 Top Tabs；每个 Tab 固定绑定一个项目，不能把一个 Tab 当作跨项目页面导航。
- `UI-WS-002`：同一项目默认最多存在一个项目 Tab。再次打开已打开项目必须激活已有 Tab，不得创建重复追踪上下文。
- `UI-WS-003`：每个项目 Tab 必须以 versioned local preferences、按 `tabID + projectID` 独立保存当前视图、搜索、筛选、排序、选中事项、Peek、按布局的稳定滚动锚点和未提交编辑草稿。切换 Tab 或应用重启后必须恢复有效状态，并把真实 SwiftUI 滚动容器定位到保存锚点；仅保存模型字段不算恢复。状态不得写入另一个项目。
- `UI-WS-004`：Sidebar 顶部和 compact 项目标题必须提供 ProjectSwitcher。ProjectSwitcher、Top Tabs 和新建 Tab 必须复用同一项目启动器，并显示已有项目、创建自定义项目、从 GitHub 导入三个入口。Regular macOS Full-Height Sidebar 的项目入口必须使用 `UI-WS-010` 的紧凑单行样式。
- `UI-WS-005`：项目启动器必须明确 GitHub 是当前唯一外部导入源。GitHub 授权、稳定 binding 或回填未接通时只能显示 pending/unauthorized/error，不得创建伪造项目、伪造 binding 或显示成功。
- `UI-WS-006`：关闭 Tab 只关闭 UI 会话，不得删除项目；关闭 Tab 或确认项目已删除时必须清理对应的 Work List restoration。Workspace 重启后必须恢复已持久化的有效 Tab 和 active Tab；项目已删除或无权访问时保留 Tab 并显示不可访问、重试和关闭入口。
- `UI-WS-007`：创建自定义项目必须调用服务端 typed command，并在成功后由当前 Tab 或新 Tab 打开；当前 Tab 存在未保存草稿时不得静默替换项目。
- `UI-WS-008`：项目 Tab 必须用文字、图标或无障碍值表达 launcher、loading、ready、unavailable 和 failed 状态，不得只用颜色区分。
- `UI-WS-009`：Regular macOS 窗口必须使用全高导航侧边栏。窗口 traffic lights 与唯一 sidebar toggle 必须位于侧边栏顶部同一水平基准线；展开态 sidebar toggle 必须贴齐侧边栏右侧，并与内容区 8pt inset 对齐；折叠态恢复按钮保留在 workspace titlebar 左侧；侧边栏从窗口顶边贯穿到底边，项目 Tabs 只能从右侧工作区边界开始。顶部使用 ProjectSwitcher；中部按“固定导航 → 收藏”分组，当前团队作为固定导航的二级信息；personal profile row 固定底部。当前快照是项目级状态，必须放在右侧 workspace titlebar 的 trailing edge，以紧凑 `workspace-snapshot-status` 入口显示 Revision 与今日完成，并通过 popover 展示完整进度；禁止把快照卡片放入 Sidebar 导航内容。Snapshot 入口不得覆盖项目 Tabs、新建 Tab 或窗口控制；宽度不足时必须收为 icon-only，同时保留完整 accessibility label/value。同一层级导航条目必须共用图标列、标签起点、左内边距和水平中心线。选中态必须是全圆角、无描边、半透明浅灰胶囊，并使用强调色图标和标签；未选中态不得绘制背景胶囊。折叠后必须保留唯一 toggle，并让右侧工作区扩展到窗口右边界。

- `UI-WS-010`：Regular macOS Full-Height Sidebar 顶部 ProjectSwitcher 必须是 44pt 单行入口，只常驻显示项目色点、项目名和切换 chevron；项目 code、Repository 名称、binding/freshness 与授权状态不得长期占据第二行，必须通过原生 help、accessibility value 和项目切换 Popover 提供。项目色点必须占用与导航图标相同的 20pt column，项目名与下方导航标签使用相同的 10pt spacing、左内边距和水平基线；整行 hit target 不得小于 44pt。该紧凑样式不得应用到 iOS/iPad regular Sidebar。

## 4.1.1 看板任务卡

- `UI-CARD-001`：看板任务卡必须采用内容驱动的两层结构：主行承载完成控件与标题，元数据行仅在存在有效元数据时出现并紧随标题下方；不得使用固定三行或固定最小高度把操作分散到四角。
- `UI-CARD-002`：主行完成控件必须与标题首行视觉垂直居中；标题是卡片的最高对比度主体。`.todo` 与 `.done` 的完成语义只能由主完成控件表达，元数据行不得再显示同心圆圈或第二个对勾；`.inProgress` / `.blocked` 使用文字或统一语义符号表达状态，不得复用完成控件图形。
- `UI-CARD-003`：人员分组看板中，列头已表达负责人时，卡片不得重复显示与当前列负责人相同的头像；仅当任务存在其他共享负责人时，以单色 `person.2` 符号和去重后的次级文字提示其余负责人。未分配列不得显示占位头像。
- `UI-CARD-004`：元数据行必须从标题文字起始线左对齐，将优先级、非默认状态文字、备注入口和必要的共享负责人提示紧凑排列；无元数据时不占行。正常优先级使用中性单色，只有 `urgent`、`blocked` 与完成态保留克制的系统语义色。
- `UI-CARD-005`：卡片内交互图标必须使用统一 SF Symbols 光学重量与单色渲染，不得同时混用高饱和填充头像、彩色实心旗帜和小号状态圆圈。完成、备注与更多操作的可访问热区不得小于 `44×44pt`，视觉符号应小于热区且保持居中。
- `UI-CARD-006`：看板交互卡片必须只使用一个原生 `Glass.regular.interactive()` 外表面，不得在玻璃下方叠加不透明内容底板、硬描边或投影。仅选中态或 Increase Contrast 允许轮廓；Reduce Transparency 必须回退到不透明系统背景。
- `UI-CARD-007`：macOS 的 `...` 更多操作仅在指针 hover 或键盘 focus 时显现并淡入，离开后淡出；`contextMenu` 始终提供编辑、查看历史和详情、完成切换与删除。iOS 保持可见的 `任务操作` 入口，且不得依赖 hover 才能操作。
- `UI-CARD-008`：卡片必须保留 `toggle-task-*`、`task-notes-*` 与 `任务操作` 稳定无障碍标识；VoiceOver 必须读出标题、状态、优先级、负责人和是否有备注。深色模式、Reduce Transparency、Increase Contrast、Reduce Motion 与 Accessibility Dynamic Type 下不得出现重叠、裁切或不可读文字。

## 4.2 R3 计划深度 UI

- `UI-R3-001`：PlannerView 必须在 view mode 不是 PeopleSchedule 时提供 visible Plan Depth entry。PeopleSchedule 不得显示 legacy Plan Depth entry。
- `UI-R3-002`：macOS 和 iOS 必须使用同一个 `KshiftPlanDepthFeatureView`。
- `UI-R3-003`：看板任务卡必须使用 Apple 原生 Liquid Glass。
- `UI-R3-004`：甘特、历史和报告必须使用稳定内容底板。
- `UI-R3-005`：报告打印和图片导出不得重新读取 live project state。
- `UI-R3-006`：R3 页面必须通过对比度、动态字号、触控区域、文字裁切和元素描述审计。
- `UI-R3-007`：Plan Depth sheet 必须提供 explicit Close action，accessibility identifier 为 `close-plan-depth`。Regular horizontal-size presentation 必须有 `860pt` minimum width 和 `700pt` minimum height。
- `UI-R3-008`：甘特任务行必须同时表达原始计划、当前目标和延期。连续延长时保留原计划段，使用独立延期段覆盖新增日期，并在原截止日绘制 marker。延期任务必须显示 `延期 N 天` 徽标。
- `UI-R3-009`：同一行连续延长不得绘制冗余长连线。只有前后区间不连续或存在多次改期时才绘制改期轨迹。改期轨迹必须使用虚线或独立 marker，并带有日期/延期文案；不得复用普通任务依赖的跨行正交箭头。
- `UI-R3-010`：甘特任务详情必须显示原始计划、当前计划、累计延期、是否逾期后改期、最近一次原因、操作者和改期时间。多次改期必须可查看每次增量。
- `UI-R3-011`：延期状态不得只依赖颜色或纹理。任务行和详情的 accessibility label 必须包含原计划、当前目标、延期天数和改期原因；普通依赖必须继续读作任务依赖。
- `UI-R3-012`：可编辑的 Plan Depth task 必须提供改期 entry。Date picker 必须拒绝 `starts_on > due_on`；保存时必须提交 reason、task version 和 project revision，并展示冲突错误。
- `UI-R3-013`：改期默认不联动。显式联动提交前，UI 必须展示服务端预览的任务数、受影响任务和日期前后差异，并提供确认/取消。失败不得把预览当作已保存结果；发生并发冲突时提示刷新及重新预览。
- `UI-R3-014`：延期预测使用单独的 `预计延期 N 天`、`预计不延期` 或 `预计延期未知` 文案，不复用事实延期徽标、任务条延期段、原截止日 marker 或改期轨迹。任务详情可查看预计完成日、计算日期和依据，并说明下界按当前完整计划工期计算，不是剩余工时估算；未知时可查看原因。VoiceOver 必须独立读出“预计”或“未知”及相应天数/原因，不靠颜色、纹理或图标区分；`UI-R3-008` 至 `UI-R3-011` 的事实延期和无障碍表达保持不变。

## 4.2 Work List UI

- `UI-WORK-001`：工作列表必须提供 List、Table、Board 和 Timeline 四种布局；四种布局必须消费同一 Work Item 筛选、排序、分组和展开结果。
- `UI-WORK-002`：List 是 Work Item 的默认布局，必须支持父事项展开/折叠、原生 sub-issue 与本地父子关系的来源标识，并显示层级缩进。
- `UI-WORK-003`：折叠父行必须显示完成数、阻塞数、逾期数、Review 数和 stale 状态；父状态保持显式，不得以派生子进度替换。
- `UI-WORK-004`：层级优先和字段优先必须可切换。字段优先至少支持状态、优先级、负责人和来源分组。
- `UI-WORK-005`：Work List 的 Board 必须按状态分列。既有人员排期看板继续按负责人分列，不得被 Work List Board 改写语义。
- `UI-WORK-006`：Table 必须支持列配置、保存视图、批量选择、筛选、排序和稳定排序提示；保存视图必须按项目持久化。
- `UI-WORK-007`：Timeline 必须显示父项/子项跨度、自然日期网格与 Today 标记；缺日期事项仍以行存在，不得伪造日期。
- `UI-WORK-008`：选择行必须打开独立 Peek 弹窗，不得挤压或拆分 Work List；Peek 打开状态和选中事项必须独立保存。Peek 关闭后不得清空选中事项，也不得重置筛选、分组、排序或滚动位置。选中对象消失或不可访问时必须清除 Peek 并显示可解释降级；有效对象被筛选排除时不得删除恢复状态。Peek 只显示 Kshift 加工后的事项摘要、关系、进度、来源和 freshness。
- `UI-WORK-009`：Peek 必须通过稳定 `KshiftOpenSourceRequest` 环境 callback 移交 provider identity，不得自行请求或渲染 provider 原文。Source Reader 消费该 request 并打开独立原文窗口/sheet。
- `UI-WORK-010`：Compact 宽度必须使用层级卡片 List，不得横向压缩完整 Table；Table 布局在 compact 宽度必须明确回退到卡片 List。
- `UI-WORK-011`：Work List 的键盘选择、展开/折叠、Peek 关闭和无障碍标签必须覆盖层级、状态、来源、父子进度、逾期和 stale 信息。
- `UI-WORK-012`：Fresh Work List 默认进入“需求单”范围，只显示 Discussion；Discussion 是需求与决策的来源事项，必须以独立“需求单”标识、来源分组和更高视觉层级突出，不得与 Check、PR 等执行事实默认混排。`全部事项` 入口必须允许通过来源筛选和来源分组查看 Issue、PR、Check、Commit 等事实。
- `UI-WORK-013`：选择 Discussion、Issue 或 PR 后，独立 Peek 弹窗默认展示只读交付流水线链路图，并定位该事项的初始节点；宏观 Stage、固定 Node、当前/推断节点、blocker、next condition 和字段矩阵必须来自同一个 `DeliveryPipelineSnapshot`。通用事项摘要、关系和来源信息作为次级“事项详情”模式保留，不得替代默认流水线视图。
- `UI-WORK-014`：macOS regular-width 项目工作区必须保持侧边栏独立占满窗口高度；项目 Tab 栏和 GitHub 同步 Banner 属于内容区顶部，不得跨越或侵占侧边栏。Work List 在 Peek 打开时仍保持全宽和当前布局密度；独立 Peek 弹窗必须提供足够宽高展示链路与规则矩阵，禁止把详情挤进固定窄侧栏。
- `UI-WORK-015`：Work List 的 regular-width 桌面工具栏必须只有一行，并以单层原生展示形态 Menu 胶囊占据 leading title 位置；不得再显示重复的工作区标题或说明副标题。该行依次承载展示形态、搜索、事项范围、筛选、一个原生「更多」菜单和唯一 primary `新建`，且 `新建` 固定在 trailing edge。刷新、交付链路、项目审计、保存视图、排序、分组、列配置和展开折叠等低频动作进入「更多」菜单，不得与高频筛选和 primary action 同权并列。结果总量、完成率和状态计数使用底部 Finder 式状态栏，不得在工具栏重复显示结果数、同步时间或 Revision 调试字段。Regular macOS 在 1142pt 窗口、标准字号下必须保持单行；单行搜索框最大宽度为 360pt，并在其右侧保留明确间距后再排列事项范围、筛选+更多和唯一 primary 新建。只有在 `horizontalSizeClass == .compact`、Accessibility Dynamic Type 或工作区内容宽度小于 860pt 时才允许换成最多两行；两行时同样必须保持单一「更多」入口。不得在窗口 toolbar 或其他标题区重复同一动作或标题；accessibility identifier 必须全局唯一。交互 Demo 只定义信息层级和空间结构，落地必须使用 macOS SwiftUI 原生控件、材质、焦点/hover/selection 与可访问效果；不得照搬 Web 的卡片、按钮或阴影外观。独立 Peek 内的流水线在宽屏必须使用主内容 + 状态侧栏的双栏布局，在窄屏回退为单栏。

## 5. Liquid Glass 边界

“应用尽用”按交互语义执行。

| 场景 | 必须使用 | 禁止行为 |
| --- | --- | --- |
| 窗口、侧栏、导航、标签栏、工具栏 | SwiftUI 系统组件；同一语义操作簇共用一个 `GlassEffectContainer`，不同操作簇使用明确间距或 `ToolbarSpacer` | 自绘替代系统材质、每个相邻控件各自形成玻璃块、无关动作融合成同一胶囊 |
| Sheet、Popover、菜单 | 系统原生 Liquid Glass | 固定透明度和高光仿制 |
| 主要操作按钮 | `.buttonStyle(.glassProminent)` | 自绘模糊背景 |
| 次要操作和浮动操作 | `.buttonStyle(.glass)` 或原生 `.glassEffect(...)` | 每控件单独创建容器 |
| 看板中可拖拽、可选择、可执行命令的任务卡片 | `Glass.regular` 外表面 | 玻璃直接承载低对比文字 |
| 人员排期任务条 | SwiftUI `Button` + `.glassEffect(.regular.tint(...).interactive(), in: Capsule(style: .continuous))` 和明亮优先级徽章 | `.buttonStyle(.glass)` 作为最终任务条、自绘玻璃、渐变、模糊和阴影 |
| 人员排期工具栏按钮 | `KshiftCompactGlassButtonStyle`、neutral glass 和 primary content | accent-tinted `.buttonStyle(.glass)`、过高的玻璃容器 |
| 窗口 primaryAction toolbar | secondary actions 使用 `KshiftCompactGlassButtonStyle`；最多一个 primary action 使用 `KshiftCompactAccentGlassButtonStyle` | 多个 `.glassProminent` actions、deep accent-tinted clusters |
| 同组相邻玻璃卡片 | 共用一个 `GlassEffectContainer` | 每卡片一个 container |
| 纯展示卡片 | 标准材质或清晰内容底板 | 用玻璃作为唯一可读表面 |
| 正文、密集表格、人员排期、长文本编辑 | 清晰内容底板 | 低对比玻璃正文 |
| AppKit 专属区域 | `NSGlassEffectView` 和 SwiftUI wrapper | 另写一套 AppKit 产品 UI |

- `UI-GLS-001`：只使用 Apple 原生材质和 API。
- `UI-GLS-002`：禁止自绘模糊、折射、噪点、渐变或高光来模拟玻璃。
- `UI-GLS-003`：看板交互卡片使用 `Glass.regular`。人员排期任务条使用 SwiftUI 原生 `.glassEffect(.regular.tint(...).interactive(), in: Capsule(style: .continuous))`。禁止把 `.buttonStyle(.glass)` 用作最终任务条。禁止自绘玻璃效果。文字和控件必须保持稳定对比度。
- `UI-GLS-004`：纯展示和密集内容默认使用标准材质。玻璃可以只作为外层容器。
- `UI-GLS-005`：同屏玻璃 effect 和 container 必须有性能上限。
- `UI-GLS-006`：超过实测预算时，优先保留导航和当前操作卡片。
- `UI-GLS-007`：使用系统语义色和 tint。禁止用玻璃透明度承载状态含义。
- `UI-GLS-008`：Window primaryAction toolbar 必须使用 one-level hierarchy。Secondary actions 使用 neutral `KshiftCompactGlassButtonStyle`。At most one primary action 使用 `KshiftCompactAccentGlassButtonStyle`。Visual height 必须为 34pt。Outer hit target 不得小于 44pt。Accent glass opacity 不得高于 `0.18` in Light Mode and `0.30` in Dark Mode。禁止 multiple `.glassProminent` actions。Full-height macOS PeopleSchedule 例外：遵循 `UI-PPL-051` 的平铺原生 toolbar 控件与唯一 `.borderedProminent` 主操作，不使用玻璃胶囊包裹。
- `UI-GLS-009`：Toolbar controls 必须按语义而不是只按位置分组。`Navigation / Period`、`View / Display`、`Utility` 和 `Primary` 是可复用的四个操作簇；同一簇内相邻 secondary controls 必须共用一个 `GlassEffectContainer` 并形成连续胶囊。不同簇之间必须有至少 8pt 的视觉间距；系统 toolbar 必须使用 `ToolbarSpacer` 或等价原生分隔，禁止用负 spacing、自绘背景或伪分隔线制造组边界。
- `UI-GLS-010`：每个导航场景最多有一个 primary action。`新建` 必须位于 trailing edge、使用独立容器和 accent glass，不得与刷新、筛选、排序、审计或 workflow action 合并。Conditional utility action 必须留在 secondary utility cluster；出现或隐藏时不得改变 primary action 的位置和语义。
- `UI-GLS-011`：Conditional toolbar controls 必须使用稳定的 `glassEffectID` 和原生 container transition。开启 Reduce Motion 时必须关闭 morph 动画；不得通过重建整个 toolbar 或替换 selected control 来触发动画。
- `UI-GLS-012`：iPad regular 与 iPhone compact 的系统 toolbar 必须使用多个 `ToolbarItemGroup` 表达语义组，并在组之间使用 `ToolbarSpacer`。禁止把 view picker、filter、refresh、audit 和 primary create 全部塞入同一个 `ToolbarItemGroup`。Compact overflow 只能吸收低频 secondary actions，`新建` 保持独立且可单手到达。
- `UI-GLS-013`：People Schedule、Work List、Board、Calendar 和 Table 必须复用同一 toolbar group primitives 与 `Navigation / Period → View / Display → Utility → Primary` 顺序。允许因可用宽度折叠控件，但不得改变组的语义或让某一组跨场景变成不同含义。Full-height macOS PeopleSchedule 必须复用 `KshiftToolbarGroup(surface: .plain)` 的语义分组，但不得恢复逐组胶囊玻璃底板；该工具栏遵循 `UI-PPL-051` 的平铺原生 macOS toolbar 语法。
- `UI-GLS-014`：系统已提供自身表面的控件不得再套 toolbar glass group。macOS toolbar 的多选项控件不得使用会同时绘制外层轨道胶囊和选中项胶囊的 segmented `Picker`；必须改为单层原生 Menu 胶囊，菜单按钮显示当前值和展开指示，其余选项在展开菜单中以 checkmark 标记。Menu 位于 `KshiftToolbarGroup` 时必须只依赖该 group 的单一 surface，按钮样式不得再添加 `.glassEffect`。iOS 可保留系统 segmented `Picker` 并放入 `surface: .plain` group。DatePicker、系统 search field 和自带材质的控件必须作为 standalone control 或 plain group 排列。`KshiftToolbarGroup` 必须支持 `surface: .glass / .plain`，plain group 只负责顺序和间距，不创建第二个容器。

## 6. 无障碍与性能

- `UI-A11Y-001`：必须支持 Reduce Transparency。
- `UI-A11Y-002`：必须支持 Increase Contrast。
- `UI-A11Y-003`：必须支持 Reduce Motion。
- `UI-A11Y-004`：必须支持 Dark Mode 和系统文字大小。
- `UI-A11Y-005`：无障碍验收必须使用可重复的自动 UI 测试。
- `UI-A11Y-006`：iOS 必须通过自动无障碍审计、触控目标和动态文字测试。
- `UI-PERF-001`：iOS 滚动、拖拽和 Sheet 切换必须有 XCUITest 性能读数。
- `UI-PERF-002`：性能读数必须记录设备、系统、测试名称和指标。
- `UI-PERF-003`：导航页面切换和页内视图模式切换必须有 Release-mode fixture、缓存状态、至少 5 次 warmup、至少 30 个样本、nearest-rank p50/p95、正确性断言和缓存构建计数。100× gate 只适用于 Kshift-owned preparation/projection/filter/sort 边界；SwiftUI layout、Accessibility traversal、Core Animation、compositing 和 GPU 必须作为 mixed 或 OS-bound 指标单独记录，不能用于满足 owned 100× gate。filter、sort、grouping、expansion、date、today、timezone 或 snapshot revision 变化必须验证缓存准确失效，禁止用 stale cache 换取性能。

## 7. UI 门禁

- `QA-UI-001`：两端 P0 页面来自同一 shared SwiftUI 实现。
- `QA-UI-002`：两端 P0 行为和验收语义一致。
- `QA-UI-003`：AppKit 和 UIKit 只出现在 adapter 或系统集成边界。
- `QA-UI-004`：Liquid Glass 使用符合本 Spec 第 5 节。
- `QA-UI-005`：Reduce Transparency、Increase Contrast 和 Reduce Motion 检查通过。
- `QA-UI-006`：自动无障碍审计、触控目标和系统文字大小测试通过。
- `QA-UI-007`：iOS 滚动、拖拽和 Sheet 切换有 XCUITest 性能读数。
- `QA-UI-008`：Windows Preview 必须通过 `UI-WIN-001` 至 `UI-WIN-005`。通过 UI 门禁不等于获得 Stable 签名或分发批准；发布范围由 [KS-RELEASE `REL-011`](release.md#4-单一写入者和-promote) 定义。
- `QA-UI-009`：导航切换与页内视图模式性能矩阵必须通过 `scripts/navigation_transition_matrix.py`；所有 100× 行必须来自相同 fixture/environment/cache state 的 Release p50/p95，且 correctness 与 cache invalidation 通过。mixed/OS-bound 指标不得提升为 Kshift-owned 100×。
- `QA-UI-010`：Markdown Live Preview 必须通过 parser/marker-visibility/format-command 单元测试、TaskEditor save/reopen round-trip、macOS 与 iOS Debug build、真实 App Before/After 截图和 AX audit。未验证 IME、undo/redo 或 marker reveal 的实现不得发布。
- `QA-UI-018`：Markdown 描述编辑器必须通过结构测试和真实 App Before/After 验证：模式名称统一为 `实时预览` / `源码`，macOS 使用无持久胶囊底的紧凑文本 Menu，iOS 保留 segmented control；字符计数仅在非空时显示；工具栏在 leading edge 按 inline/block/link 紧凑分组，macOS pointer hit target 至少 `32pt`、iOS 触控目标至少 `44pt`，inactive 图标保持主文本对比度且 active/hover 有明确反馈；描述行使用系统分组背景，不得额外添加 accent tint 或嵌套圆角灰底；quick-edit、compact sheet、regular detail 与 compact detail 的编辑视口分别为 `96pt`、`132pt`、`448pt` 和 `360pt`；空内容未聚焦时显示 placeholder，聚焦或输入后立即隐藏且不得与光标重叠；源码模式与实时预览模式的工具区高度一致；同时覆盖 Light、Dark、Accessibility 3、AX audit 和 save/reopen round-trip。
- `QA-UI-019`：Task editor HIG form audit 必须通过结构测试和真实 App 验证：Task editor sheet 与 anchored new-task/quick-edit popover 内容区均不得含渐变、glass card、`ultraThinMaterial` 或 `GlassEffectContainer` 表单底板；必须共用系统原生 `Form(.grouped)` 与固定列宽 label/control 表单；主标签列固定宽度且左对齐，所有行的首列标签共用同一左缘、控件共用同一控件左缘，次列标签左对齐并紧跟其控件，禁止尾部对齐造成标签左缘参差；标题为首行无边框输入，描述紧随其后；regular sheet 与 regular popover 上优先级与状态同一行、开始日期/截止日期/工时同一行；regular popover 使用 `640pt × 620pt` 参考尺寸，三个日期与工时原生控件必须完整容纳且不得裁切、截断或缩小；compact 或 Accessibility 大字号回退垂直 label/control 行；优先级与状态必须均为紧凑同口径平铺分段选择器，不得使用下拉菜单：优先级为 P0/P1/P2/P3 彩色语义分段（P0 红、P1 橙、P2 蓝、P3 中性灰），状态为待处理/进行中/受阻/已完成语义色分段（待处理灰、进行中蓝、受阻橙、已完成绿）；两者逐项以文字和语义色区分且不能只靠颜色，使用中性轨道与当前值语义色的浅底/描边，选中态必须对应当前值语义色且不得统一显示蓝色，并通过 `accessibilityRepresentation` 保留原生 segmented Picker 的 AX 组/单选语义；负责人为原生 menu，日期为 compact DatePicker，工时为数字输入 + Stepper + `小时 / 天` 单位组；popover 必须完整呈现标签编辑器；详情模式使用至少 `448pt`（regular）/ `360pt`（compact）大编辑视口，且不得显示“编辑基于任务版本”等内部元数据行；控件高度、行对齐和字段可读性一致；负责人菜单的可见内容（头像）必须与优先级/状态分段选择器、DatePicker、工时输入框共用同一可见控件左轴；覆盖 Light、Dark、Accessibility 3、AX audit 和 save/reopen round-trip。
- `QA-UI-020`：Markdown TODO 与有序 TODO 必须通过 formatting-engine / parser / toolbar composition / Live Preview styler / read-only renderer 单元测试和真实 App Before/After 验证：工具栏包含 `待办事项` 与 `有序待办` 按钮及稳定 AX identifier；空行、单行、多行选区的插入、编号递增、重复切换与列表类型转换均正确；Light、Dark、Accessibility 3 下 checkbox 与标记无裁切，AX audit 0 issues；macOS / iOS Debug build、R0、catalog、platform/UI boundaries、CLI contract 与 reverse coverage 实际通过，未运行项必须写明原因。
- `QA-UI-021`：交付链路详情 Apple HIG 审计必须通过结构测试和真实/渲染 fixture 验证：core List/Section 使用系统背景与原生行，不出现嵌套材质卡片、硬边框、圆角内容底板、胶囊状态装饰或横向阶段/节点卡片轨道；Light/Dark、Accessibility 3、regular 1180×1420、narrow 760×1260 与 WorkItemPeek 540×760 均无裁切或溢出；阶段/节点/规则筛选、DisclosureGroup、只读/截断/权限/加载/刷新失败状态和全部既有 AX identifier/label 保持可达。必须运行 DeliveryPipeline、WorkItemProjection、R0、macOS build；真实 AX/VoiceOver/性能未运行时逐项记录原因。
- `QA-UI-022`：Full-height macOS PeopleSchedule 工具栏重构必须通过结构测试、真实 App Before/After 与 AX 审计：1142pt 窗口下标题栏下方只有一条合并工具栏，global `mac-workspace-toolbar` 不重复；工具栏使用单一系统 `.bar` 表面与平铺原生控件，不得把每个语义组包成 Liquid Glass 胶囊；语义顺序为 Navigation → View → Count → Search → Utility → Primary；展示方式 `schedule-presentation`、周期 `schedule-period`、密度 `schedule-density` 必须分别使用原生 segmented/menu 控件并直接可达，禁止保留 `schedule-display-options` 合并摘要菜单；统计为 Secondary Label；所有 direct/overflow controls 提供 help/label/value，filter active 态可辨；`schedule-overflow` 包含 refresh 与 settings，传入项目审计入口时同一菜单可达且 macOS full-height 不重复 Sidebar 的 `project-audit`；窄宽度与 Accessibility 3 使用 overflow/最多两行回退，无裁切和重复 AX identifier；搜索框使用共享 SwiftUI 系统风格圆角矩形（7pt 连续圆角、细边框、focus ring、清除按钮，无重描边胶囊）且新建操作使用唯一 `.borderedProminent` `新建` 按钮。必须运行 ToolbarCompositionTests、WorkspaceSnapshotToolbarTests、PeopleScheduleTests、完整 Swift tests、R0、macOS 构建和 Light/Dark/1142pt/narrow 截图；真实 VoiceOver/性能未运行时逐项记录原因。

- `QA-UI-011`：Liquid Glass toolbar 必须通过 semantic-group composition tests、macOS 与 iOS Debug build、真实 App Before/After 截图、AX audit 和 compact touch-target 检查；必须验证同一语义簇只有一个连续 container、不同组有明确 spacer、每个导航场景最多一个 primary action。
- `QA-UI-012`：PeopleSchedule density metrics 必须有单元测试和真实 App Before/After。macOS compact density 必须验证 `26pt` visual height、`32pt` pointer hit target、`32pt` lane pitch 和 `36pt` single-lane row；iOS 必须继续验证 `36pt` visual height 与 `44pt` touch target。负荷矩阵必须另行验证 macOS compact `48pt` 基础行高、每格最多 2 条任务摘要与原生 `+N` overflow Menu、相对旧固定 `84pt` 行高的可见人员行容量提升至少 25%，以及 Light、Dark、Accessibility 3 下无裁切。
- `QA-UI-013`：Regular macOS workspace snapshot 与 People Schedule adaptive toolbar 必须通过结构测试、真实 App Before/After、Snapshot popover 交互、AX audit 和 1142pt 窄窗口截图。必须验证 Sidebar 不再包含快照卡片、Snapshot 入口全局唯一、1142pt full-height 人员排期仅显示标题栏和一条合并工具栏、窄宽度 overflow/回退无裁切且 utility controls 均可达。
- `QA-UI-014`：Toolbar surface 测试必须验证 macOS 多选项工具栏使用单层 Menu 胶囊，Menu 外没有第二层玻璃或 segmented 轨道；iOS 继续验证原生 segmented `Picker` 位于 plain group；纯裸按钮组仍形成连续 glass cluster。Work List layout/scope、People Schedule presentation/period/density 和 compact Planner view picker 必须覆盖 Light、Dark、Accessibility 与 1142pt 截图（平台适用时）。

- `QA-UI-015`：Regular macOS Full-Height Sidebar ProjectSwitcher 必须通过结构测试、真实 App Before/After、Light/Dark/Accessibility 3、1142pt 窗口和 AX audit；必须验证 44pt 行高、项目名与导航标签对齐、无常驻副标题、完整 help/AX value，以及 iOS/iPad regular 原样式不变。

- `QA-UI-016`：Regular macOS Work List 必须在 1142pt 窗口、标准字号下通过真实 App 截图和结构测试验证单行工具栏；搜索框不超过 360pt，`新建` 位于 trailing edge。还必须验证 Accessibility 3 与内容宽度小于 860pt 时回退两行、控件无 overlap/clipping、全部既有 AX identifier 可达。

- `QA-UI-017`：Regular macOS Full-Height Sidebar 展开态必须通过结构测试、真实 App Before/After、Light/Dark/Accessibility 3 与 AX audit 验证 sidebar toggle 位于右侧 8pt inset；同时验证折叠态恢复入口、44pt hit target、help、快捷键和唯一 `mac-sidebar-toggle` identifier。

## 7.1 人员排期工作区

- `UI-PPL-001`：`PlannerViewMode` 必须包含人员排期。视图切换器和侧栏必须把人员排期放在首位。
- `UI-PPL-002`：macOS 和 iOS 必须使用同一个 `PeopleScheduleView`。禁止复制平台页面。
- `UI-PPL-003`：人员行必须显示头像、姓名、角色、任务数、进行中数量、P0 数量和折叠按钮。
- `UI-PPL-004`：人员列默认宽度为 `196pt`。日期列宽度必须限制在 `96pt` 至 `360pt`。
- `UI-PPL-005`：密度必须包含紧凑、标准和宽松。默认密度为紧凑。
- `UI-PPL-006`：常规 macOS 时间轴任务条必须使用 SwiftUI `Button`、`.buttonStyle(.plain)` 和原生 `.glassEffect(.regular.tint(...).interactive(), in: RoundedRectangle(cornerRadius: 8, style: .continuous))`；compact 任务条继续使用 `Capsule(style: .continuous)`。Regular timeline Light Mode 的 tint opacity 必须为 `0.14`，Dark Mode 必须为 `0.24`；整条任务条不得使用高饱和大色块。macOS regular pointer density 使用三档 metrics：紧凑 `26pt` visual height / `32pt` hit target / `32pt` lane pitch / `36pt` single-lane row；标准 `30pt` / `36pt` / `38pt` / `42pt`；宽松 `34pt` / `40pt` / `44pt` / `48pt`。iPad 与 iPhone 的 task bar 继续使用 `36pt` visual height 和不得小于 `44pt` 的 external hit target；touch lane pitch 继续为紧凑 `40pt`、标准 `48pt`、宽松 `56pt`。日期 slice 的水平 inset 在 macOS pointer density 下为 `6pt`，touch 下为 `8pt`。标题宽度必须按任务条剩余宽度计算，使用 tail truncation，并 clip 到圆角矩形边界。禁止把 `.buttonStyle(.glass)` 用作最终任务条。禁止纯黑背景、自绘玻璃、渐变、模糊和阴影。P0 徽章使用 `#D92D3A`，P1 徽章使用 `#FFC400`，P2 徽章使用 `#0066FF`，P3 徽章使用 `#5F6368`；priority badge 仅用于表达优先级，状态语义继续由 `UI-PPL-017` 的独立状态徽章表达。结构和标题必须保持 WCAG AA 对比度。
- `UI-PPL-007`：已完成任务使用完成状态图标表达。禁止降低整条任务条的文本对比度。状态控件使用原生菜单显示状态文字和图标。悬停不得自动打开状态菜单。
- `UI-PPL-008`：任务泳道必须避免重叠。任务排序先使用优先级，再使用状态权重。
- `UI-PPL-009`：横向裁切任务必须把标题吸附到视口可见边缘。完整可见任务必须把标题放回任务起点。
- `UI-PPL-010`：每条泳道最多显示一个路标。路标不得覆盖可见任务。跨周期定位必须先切换周期。
- `UI-PPL-011`：常规时间轴中的任务可以拖到其他人员或其他日期。任务边缘可以调整开始日期或截止日期。紧凑列表中的任务可以拖到其他人员分组；日期通过任务编辑器修改。
- `UI-PPL-012`：人员排期必须支持标题、说明和标签搜索，以及负责人、状态、优先级和标签筛选。
- `UI-PPL-013`：项目偏好必须保存当前日期、横向位置、人员列宽度、日期列宽度、显示密度、折叠状态和视图选择。
- `UI-PPL-014`：人员排期必须提供网格语义、图标按钮标签、键盘焦点、悬停预览和 Reduce Motion 行为。
- `UI-PPL-015`：`compact` 水平尺寸类必须使用按人员分组的纵向任务列表。任务条必须使用 UI-PPL-006 的全宽原生染色玻璃、`Capsule(style: .continuous)` 和单行标题。常规水平尺寸类继续使用人员×日期时间轴。
- `UI-PPL-016`：人员排期模式不得显示重复的 `SummaryStrip`。Regular horizontal-size class 的任务数量显示在排期工具栏。Compact horizontal-size class 的任务数量显示在排期内容区顶部，只统计当前周期内的任务。人员分组标题显示各自的任务数量。
- `UI-PPL-017`：任务状态徽章必须使用 22pt 外框、2pt 状态语义色环、白色中性内盘和 `11pt` heavy 状态符号。`todo` 使用 `circle.dashed` 和 `#8E8E93`/`#4B4B50`。`inProgress` 使用 `clock.fill` 和 `#0A84FF`/`#0057C8`。`blocked` 使用 `exclamationmark.octagon.fill` 和 `#FF453A`/`#A61B1B`。`done` 使用 `checkmark` 和 `#30D158`/`#0F7A3D`。优先级由独立 priority badge 表达，不得把 blocked 红色与 P0 红色合并为同一状态语义。状态菜单保持 44pt 触控区域。
- `UI-PPL-018`：Planner toolbar 和 PeopleSchedule toolbar 的 action buttons 必须使用 `KshiftCompactGlassButtonStyle`。Visual height 必须为 34pt。Outer hit target 不得小于 44pt。Content 必须使用 primary color。Glass 必须使用 neutral `.glassEffect(.regular.interactive())`。禁止 accent-tinted `.buttonStyle(.glass)` 和 oversized glass container。Schedule toolbar 的 vertical padding 必须为 4pt，minimum height 必须为 52pt。
- `UI-PPL-019`：macOS work area 必须将 vertical wheel route 到 nearest vertical scroll view。Shift + wheel 必须 route 到 nearest horizontal scroll view。Wheel routing 必须保留 precise scrolling deltas。Event handling 必须位于 `KshiftAppKitAdapter`。
- `UI-PPL-020`：Click blank schedule day cell 必须使用 clicked person 和 clicked date 创建 local `TaskDraft`。交互必须打开 `TaskEditorView` 的 `popover` presentation。Regular popover reference size 必须为 `640pt × 620pt`，并让优先级/状态、负责人、开始日期/截止日期/工时分别保持紧凑行；compact 或 Accessibility 大字号回退垂直行。该交互不得设置 root `editorDraft` 或复用 sheet presentation。
- `UI-PPL-021`：Regular horizontal-size PeopleSchedule 必须隐藏 PlannerView 的 global date navigation row。Schedule toolbar 必须是唯一 date 和 period navigation source。Schedule toolbar 必须包含 date picker、presentation、period、density、sort、filter 和 settings（settings 可以位于 overflow menu）。The filter action 必须打开 `FilterPopover`，不得复用 clear-selection behavior。Full-height macOS regular 必须使用 `UI-PPL-051` 的唯一合并工具栏，不再额外渲染 `macWorkspaceToolbar`。Compact horizontal-size class 必须保留 view picker，并只使用一条 schedule toolbar row：上一周期、今天、下一周期、sort、filter 和 overflow menu。Overflow menu 必须包含 period、refresh 和 layout settings。iOS compact 的 overflow menu 必须在顶层提供「项目审计」；从人员排期最多两次点击打开当前项目的只读审计列表。列表必须复用 macOS 的项目审计投影与顺序（FR-HIS-005），支持动态文字换行，不得为入口增加工具栏按钮或周条占用。Compact PeopleSchedule 不得显示 PlannerView compact action bar，并不得显示 duplicate filter action。
- `UI-PPL-022`：Sidebar footer 的 trailing action 必须是 settings gear button。该按钮必须打开 `KshiftAppSettingsView`。Settings surface 必须包含 schedule layout controls、system accessibility shortcut 和 about information。禁止将 system accessibility settings 作为 footer button 的直接 action。Button accessibility identifier 必须为 `settings-button`。
- `UI-PPL-023`：Task bar 必须在 pointer hover 450ms 后显示 adjacent preview panel。Preview panel 必须显示 title、status、priority、assignee、date、tags 和 rendered Markdown detail。Preview panel 必须是 read-only，并使用 accessibility identifier `task-preview-<task-id>`。
- `UI-PPL-024`：Task detail 和 task editor 必须使用 shared Markdown workspace，并通过 `实时预览` / `源码` 模式切换；`实时预览` 为默认模式，`源码` 是原始 Markdown escape hatch。Existing task detail 必须打开 editable `TaskEditorView` sheet。完整 sheet 与 quick-edit popover 必须复用同一 Markdown 编辑面。Preview 必须支持 heading、paragraph、bullet list、numbered list、blockquote、divider 和 fenced code block；inline Markdown 必须保留；`详情` mode 必须提供 large editing surface。
- `UI-PPL-025`：Regular task detail 和 task editor sheet 必须为 `800pt × 720pt`。Titlebar 必须使用 classic macOS window structure：`52pt` system-material bar、centered `13pt` semibold `修改任务` or `新建任务` title、leading red traffic-light close control、draggable chrome surface、trailing neutral small `简约` / `详情` segmented control and bottom separator。Close control 必须使用 `28pt` macOS hit target，并只在 hover 时显示 xmark glyph。`简约` mode 必须按原生分组表单顺序显示：首行无边框大号任务标题、Markdown workspace、同一行的优先级与状态、独立行的负责人、同一行的开始日期/截止日期/工时、标签编辑区。Compact 水平尺寸类、内容宽度不足或 Accessibility 大字号必须回退为垂直 label/control 行。`详情` mode 必须聚焦 Markdown workspace，并提供大编辑视口（regular macOS 至少 `448pt`、compact 至少 `360pt`）；不得显示“编辑基于任务版本”等内部元数据行。禁止使用自定义彩色胶囊替代系统控件。Schedule task editor popover regular width 必须为 `640pt`，以完整容纳 start date / due date / duration 同一行。
- `UI-PPL-026`：Toolbar、planner floating action、board column action、calendar action and macOS menu 的 new-task action 必须打开 `TaskEditorView` popover。禁止 new-task action 使用 sheet。Popover 必须 anchor 到 initiating control；menu shortcut 可以 anchor 到 toolbar New Task button。Existing-task quick edit from a schedule task bar, board task card, or table task row must follow `UI-EDIT-001`。Task-detail sheet 保持完整编辑 surface。
- `UI-PPL-027`：Sidebar 的 project selection 和 planning-view selection 必须使用 typed selection。Click planning-view row 不得写入 `selectedProjectID`。`selectProject` 必须 reject identifiers that are absent from the loaded project list。
- `UI-PPL-028`：Task editor sheet 内容区必须使用系统语义背景（纯色或系统 window/grouped background），禁止彩色渐变壁纸、装饰性背景、`ultraThinMaterial` 或玻璃卡片作为核心表单底板；半透明/材质只允许用于 titlebar、footer、导航、toolbar 和 popover 等工具层。表单必须使用系统原生 `Form(.grouped)`（或等价的固定标签列左对齐、控件左对齐表单），以系统分组容器和 inset divider 组织字段；字段不得再套独立的 glass card、自定义大圆角卡片或双层圆角输入框。Footer 必须固定在面板底部并使用系统 bar/material。
- `UI-PPL-029`：PeopleSchedule person header 不得使用 overlay 绘制 task metrics。Name 与 disclosure 必须位于首行；role 与 metrics 必须位于次行。Name 和 role 必须在 metrics 之前 tail truncate。Expanded header 必须显示 task count；in-progress 和 P0 metrics 只在 count 大于 0 时显示。Header 在 `168pt` 最小人员列宽下不得发生 text 与 metric overlap。
- `UI-PPL-030`：macOS Window toolbar 的 primary actions 不得添加局部 `.glassEffect`。系统 toolbar group 必须提供唯一 Liquid Glass surface。Filter、refresh 和 audit 必须使用原生 borderless toolbar buttons。New Task 必须使用 accent tint 和原生 button interaction。禁止 double glass、double border 和 custom 44pt toolbar hit frame。
- `UI-PPL-031`：Schedule sort menu 不得使用 nested `Picker` submenu。`手动顺序`、`优先级`、`标题` 和 `最近更新` 必须直接显示在 first-level menu。Current option 必须显示 native checkmark。Option selection 必须立即 update `sortOption`，不得保留 redundant `排序` parent item。
- `UI-PPL-032`：Existing task detail footer 必须显示 `历史`、`复制`、`删除`、`取消` 和 `保存`。History button 必须打开 task-history popover。Copy 必须 create a duplicated task through `saveTask`。Delete 必须 use the shared project deletion confirmation。Save 必须 preserve expected task version。
- `UI-PPL-033`：Task detail mode switching must use a short snappy transition，and must respect Reduce Motion。The close action must use native macOS traffic-light interaction。Accent tint must be restrained to selected controls and the primary Save action；form content must not use ambient background tint。
- `UI-PPL-034`：Task detail titlebar 不得使用 oversized leading title block or `NavigationStack` toolbar that renders actions outside the titlebar。Title 必须在 bar 中居中。Close action 必须位于 leading edge，并必须呈现为 native macOS red traffic-light control。Control frame 必须为 `28pt` macOS target；12pt red disc 必须使用 hover-only xmark。Titlebar blank surface 必须提供 window-drag interaction。Mode control 必须位于 trailing edge，使用 neutral-tinted small segmented control。Titlebar 必须使用 `52pt` system bar material and a `0.5pt` separator。
- `UI-PPL-035`：`FilterPopover` 必须使用 `300pt × 580pt` 固定尺寸、fixed header and footer。Filter content 必须使用 compact multi-select chips，不得恢复 vertical switch rows。Assignee chips 必须使用 adaptive two-column grid。Status 和 priority chips 必须分别使用 four-column grids。Tags 必须使用 adaptive grid。Sort options 必须使用 two-column grid。Selected chips 必须使用 tint、outline、`selected` accessibility state and `已选择` accessibility value。Wide selected chips 必须同时显示 checkmark。Selected compact chips 必须保持 primary text contrast；禁止把 bright P1 yellow or neutral todo tint 用作 white-text solid fill。Header 必须显示 active-condition count and enabled reset action。Footer 必须显示 filtered-task count and prominent `完成` action。Popover 在右侧 toolbar anchor 下不得发生 clipping、overlap or dead space。
- `UI-PPL-036`：Compact PeopleSchedule 必须隐藏 duplicated global day-navigation row，并只保留一个 schedule navigation row。Accessibility text sizes 必须把 compact person role and metrics reflow below the name。Person header 必须保持在 window bounds 内，不得发生 horizontal clipping。
- `UI-PPL-037`：Compact PeopleSchedule 必须在 schedule toolbar 下方显示固定的 week strip。Week strip 只列出有任务的周，并始终包含本周和所选周。每个 week chip 显示日期范围和任务数量；跨周任务在每个重叠的周计数。Tap week chip 必须切换到 week period 并显示该周。Week chip 文字必须使用 strong text color，selection 使用 tint 和 accent border，并支持 Dynamic Type。Compact task bar 必须显示完整日期范围。
- `UI-PPL-038`：Compact `NavigationStack` 不承载 toolbar items 时，必须使用 `.toolbarVisibility(.hidden, for: .automatic)` 隐藏空 navigation bar。Project title 必须直接位于 status bar 下方。System search 必须保留在 bottom toolbar 并保持可用。
- `UI-PPL-039`：Compact PeopleSchedule 的纵向人员列表末尾必须保留不小于 floating add button 直径加两倍外边距（`FloatingAddButtonMetrics.clearance`，当前 88pt）的底部 inset。滚动到底部时，最后一张人员卡片必须完整位于 floating add button 上方并保持可交互；标准字号、Accessibility XXXL 和 Dark Mode 均适用。Floating add button 的 48pt 视觉尺寸和 44pt 最小触控目标不变。
- `UI-PPL-040`：Regular macOS PeopleSchedule 不得在窗口 chrome 之后重复绘制项目标题和日期大标题；人员排期必须使用单一内容工具区。工具区必须使用系统原生工具栏语义分组；full-height macOS regular 的完整控件、平铺材质、响应式回退与 AX 规则由 `UI-PPL-051` 定义，不得再叠加旧展示菜单胶囊或第二套 toolbar。非 full-height 的 regular 布局继续使用 `ViewThatFits(in: .horizontal)`，宽窗口单行、窄窗口最多两行；禁止用横向 ScrollView 隐藏或裁切右侧 utility group。窗口 toolbar 与排期 toolbar 的 accessibility identifier 必须全局唯一；AX audit 必须拒绝重复 identifier。
- `UI-PPL-041`：PeopleSchedule 的 `负荷矩阵` 与 `时间轴` 必须共享同一 selected date、schedule period、filter、sort、person rows 和 task snapshot。时间轴保留既有任务条、Quick Edit、拖拽改期、人员重分配、状态菜单、路标和键盘/VoiceOver 行为。负荷矩阵必须显示每个人员 × 自然日的任务数，空白格点击创建带当前人员/日期的 TaskDraft，任务摘要点击复用 Quick Edit。切换展示形态不得改变任务事实或写入 revision。
- `UI-PPL-042`：Regular macOS 时间轴的多日任务条必须按自然日列对齐，绘制内部日分隔、起止边界和跨度标签；当任务条宽度至少 `220pt` 时显示 `N 天` 或等价范围标签，并按所有可见 trailing label、间距和 padding 求和预留空间，禁止与标题重叠。macOS pointer density 的 hit target 不得跨入相邻 lane；hover resize boundaries 必须限制在当前 lane 和任务条可见高度内，不得制造额外纵向留白。日分隔、跨度标签和 resize boundary 不得改变任务事实、拖拽区域或 VoiceOver 标签。Compact 任务条不要求日分隔或往返边界。
- `UI-PPL-043`：Task editor 的 Markdown workspace 必须提供 `实时预览` 与 `源码` 两种模式，界面与无障碍文本不得混用英文 `Live Preview`。`实时预览` 是新建和已有任务的默认模式；`源码` 是原始 Markdown escape hatch。Markdown source 是唯一持久化 truth，attributed presentation 不得写回 `description_markdown`。完整 sheet 与 quick-edit popover 必须复用同一实时预览编辑面。
- `UI-PPL-044`：实时预览模式的非活动 syntax 不得显示 Markdown 控制标记，包括 heading prefix、quote marker、emphasis/strikethrough delimiter、inline-code delimiter 和 link destination。非活动 bullet 可以显示 rendered `•`，但 backing string 必须保持 Markdown `-`；当 caret 或 selection 进入对应 block/span 时，该范围必须显露原始标记，且 selection、caret、IME composition 和 undo stack 不得跳变或丢失。Marker 显隐只能改变 presentation mapping/attributes，不得改变 backing string。
- `UI-PPL-045`：Markdown formatting toolbar 必须位于模式控制下方并作用于当前 selection：有选区时 wrap/replace selection；无选区时插入可继续输入的结构；重复应用同一格式必须安全 toggle off。工具栏至少包含 bold、italic、strikethrough、inline code、heading、bullet list、numbered list、quote 和 link，并按 inline formatting、block formatting、link 三个语义组在 leading edge 紧凑排列，组内间距 `2pt`、组间用原生 divider 与 `8pt` 间距分隔。macOS mode control 必须使用无持久填充胶囊的紧凑文本 Menu（当前中文模式名 + chevron，悬停时提供轻量反馈）；iOS 保留原生 segmented control。字符计数只在内容非空时显示，并位于 header leading 标题之后。Toolbar 不得强制切换到源码，不得把内容追加到文档末尾；切到源码模式时必须以同高的源码提示行占位，禁止整体布局跳动。当父级已经提供编辑 surface 时，toolbar 和 editor 不得再绘制第二层圆角灰底。所有按钮必须提供 accessibility label/help/value，保留 hover/selected 视觉反馈与 macOS keyboard shortcut；macOS pointer hit target 至少 `32pt`，iOS 触控目标至少 `44pt`。
- `UI-PPL-046`：Live Preview parser、marker visibility resolver、display/source round-trip 和 formatting commands 必须位于 shared SwiftUI layer；AppKit/UIKit 不得进入 shared target。macOS 和 iOS 对同一 fixture 必须产生相同 Markdown backing string、syntax spans 和 format-toggle 结果。VoiceOver、Dynamic Type、Dark Mode、Reduce Motion/Transparency 以及 paste/cut/select-all 必须通过。

- `UI-PPL-047`：Task editor sheet 与 anchored task popover（新建/quick-edit）的 Markdown workspace 必须形成单一中性编辑 surface：header、格式工具栏或源码提示行和编辑画布由同一个外层容器承载，子区域不得再添加嵌套圆角背景，描述区外层不得使用 accent tint 玻璃底。空描述在未聚焦时显示可操作 placeholder；获得焦点或输入后立即隐藏，不得与插入光标重叠，也不得依赖失焦才出现或消失。popover、compact sheet、regular detail 与 compact detail 的编辑视口高度必须分别为 `96pt`、`132pt`、`448pt` 和 `360pt`；详情模式不得显示“编辑基于任务版本”静态元数据行；源码模式必须保留与工具栏同高的提示行。
- `UI-PPL-048`：Task editor sheet 与 anchored new-task/quick-edit popover 的字段保持同一套原生 label/control 对齐：主标签列使用固定宽度并将标签左对齐，所有行标签左缘与控件左缘分别共用同一轴线，禁止尾部对齐造成标签左缘参差；首行任务标题必须为无边框大号 `TextField`，不得额外显示“任务名称”标签；描述行使用 shared Markdown workspace。优先级与状态必须使用同一套紧凑平铺分段选择器（同等轨道、选中滑块、字号与热区规则），禁止使用下拉列表：优先级为 P0/P1/P2/P3，逐项使用统一优先级语义色（P0 红、P1 橙、P2 蓝、P3 中性灰）；状态为待处理/进行中/受阻/已完成，逐项使用统一状态语义色（待处理灰、进行中蓝、受阻橙、已完成绿）；两者均以文字与语义色共同区分选项，选中态使用当前值语义色的浅底和描边，禁止所有选项共用同一个蓝色选中态，也禁止用同一颜色混淆不同语义；视觉控制保留原生分段控件的轨道/滑块形态，并通过 `accessibilityRepresentation` 暴露原生 segmented Picker 的组与单选语义；负责人必须使用原生 menu，显示头像、姓名和 chevron；开始/截止日期必须使用 compact `DatePicker`；工时必须使用数字输入框 + 原生 `Stepper` + 原生 segmented `小时 / 天` 单位组，在现有 date-range 模型下按 `1 天 = 8 小时` 换算并按整天边界保存，精确小时持久化不在本规则内。Regular sheet 与 regular popover 上优先级与状态同一行、开始日期/截止日期/工时同一行；regular popover 参考尺寸为 `640pt × 620pt`，三字段行必须完整容纳开始日期、截止日期、工时输入框、Stepper 和 `小时 / 天` 单位组，不得裁切、截断或压缩原生控件；compact 或 Accessibility 大字号回退垂直。所有控件使用系统 control size，保持同一行垂直对齐和一致高度；负责人菜单的可见内容（头像）必须与优先级/状态分段选择器、DatePicker、工时输入框的可见左缘对齐，禁止因菜单内部前导 padding 造成可见错位，macOS regular 控件可点击高度至少 `24pt`、compact 至少 `44pt`；行内不得使用自定义圆角边框、阴影或高饱和色块，同一窗口只保留一个主要 accent。

- `UI-PPL-049`：Regular macOS 负荷矩阵必须复用 `model.scheduleDensity` 的 density metrics：macOS pointer compact / standard / comfortable 的基础人员行高分别为 `48pt` / `60pt` / `84pt`，并随 Dynamic Type 缩放；iPad regular 基础行高分别不低于 `56pt` / `64pt` / `84pt`。compact 与 standard 每个单元格最多直接显示 2 条任务摘要，comfortable 最多 3 条；超出上限的任务必须通过原生 `+N` Menu 访问并复用 Quick Edit。矩阵行不得固定为 `84pt` 导致空行或低任务行浪费垂直空间；空白格 hover `+`、任务摘要 Quick Edit、拖拽改期/改派、任务语义色、行/列分隔保持不变，且任务摘要与 overflow Menu 不得裁切或重叠。
- `UI-PPL-050`：shared Markdown formatting 必须支持 TODO 与有序 TODO。Toolbar block formatting 组在 bullet / numbered list 旁提供 `待办事项`（已创建 `- [ ] `）与 `有序待办`（已创建 `1. [ ] `、`2. [ ] ` 等递增前缀）命令；对当前行或多行选区应用时逐行写入前缀，再次应用同一命令必须移除完整前缀，在 bullet / numbered / todo / ordered todo 之间切换必须先移除旧列表标记，不得叠加双前缀。`MarkdownLivePreviewDocument` 必须识别无序 `- [ ]` / `* [ ]` / `+ [ ]`（含 `[x]` / `[X]`）与有序 `1. [ ]`（含 `[x]` / `[X]`）任务列表；Live Preview 必须返回对应 active format、保持 backing Markdown truth 与 selection / IME / undo 不变，render `[x]` 为完成态文本。`KshiftMarkdownText` 必须为两类 TODO 渲染可识别的 checkbox 图标，checked 项显示完成态；不得新增独立 Todo 数据模型或持久化合同。
- `UI-PPL-051`：Full-height macOS regular PeopleSchedule 顶部只能有两层：窗口标题栏（项目标签、项目新建 Tab 与快照状态）与其下唯一一条人员排期工具栏；不得同时渲染 `macWorkspaceToolbar` 与 `PeopleScheduleView.regularScheduleToolbar`。工具栏必须使用单一系统 `.bar` 表面、底部 hairline 和平铺原生 macOS 控件（`KshiftToolbarGroup(surface: .plain)` 仅保留语义分组与 AX identifier），不得把导航、视图、工具或主操作逐组包成 Liquid Glass 胶囊或把多个控件塞进同一颗摘要胶囊。分组顺序为 Navigation → View → Count → Search → Utility → Primary：navigation 使用 `< / 今天 / >` 无边框图标/文本按钮与原生 compact `DatePicker`，`今天` 显示清晰文本和 calendar 符号；view 必须直接提供三个可识别原生控件：带 SF Symbol、tooltip 与完整 AX 值/标签的展示方式 segmented（`schedule-presentation`）、周期 segmented（`schedule-period`）和带可见“密度”标签的 pop-up（`schedule-density`），禁止重新引入 `schedule-display-options` 或 `负荷矩阵 · 月 · 紧凑` 这类合并摘要胶囊；统计使用 Secondary Label、caption 和 monospaced digit；搜索使用共享 SwiftUI `WorkspaceSearchField` 的系统风格圆角矩形（7pt 连续圆角、轻填充、细边框、focus ring、清除按钮，无重描边胶囊）并保留 `mac-workspace-search-group` / `workspace-search-field`；utility 使用 32pt 无边框图标按钮和原生 menu/popover 提供排序、筛选、`ellipsis` 更多；primary 只保留一个 `.borderedProminent` `新建` 按钮（带文本、图标、help 和 `toolbar-add-task` / `add-task` 标识）。排序、筛选、更多与新建必须提供 label、help 和 value；filter active 态必须使用明确语义符号与 accent，不得用大色块。刷新与排期布局设置只能放入 `schedule-overflow` 菜单；传入项目审计入口时也放入同一 overflow，full-height macOS 继续由 Sidebar 的 `project-audit` 作为唯一入口，不在工具栏重复。1142pt 窗口（约 906pt 内容宽度）必须保持单行且无裁切；低于 `860pt` 内容宽度回退最多两行；宽度低于 `620pt` 或 Accessibility 大字号时低优先级 utility 折叠进 overflow。搜索、日期导航、视图上下文、统计和唯一 primary 在全宽度范围内保持可读，禁止重复 filter/refresh 或恢复被移除的第二个工具栏。本规则取代 `UI-GLS-008` 对 full-height macOS PeopleSchedule 工具栏的玻璃胶囊按钮约束。

### 7.2 GitHub 原文 Source Reader

- `UI-SRC-001`：macOS Source Reader 必须使用应用级 modeless `WindowGroup`；同一 source 默认聚焦已有窗口，不同 source 可同时打开多个窗口，显式复制必须创建独立实例。iOS compact 使用 full-screen sheet。
- `UI-SRC-002`：原文正文、comments、作者、来源时间和深链属于 GitHub source 区；Kshift project、binding、permission、freshness 和本地 identity 必须放在明确标注“不是 GitHub 原文”的独立 context 区，禁止在原文区注入 summary、AI 结论、进度或关系推断。
- `UI-SRC-003`：Body 必须先于 comments 展示；comments 按 provider position 稳定排序并按 comment identity 去重。分页加载后继续维持 provider order，不得按客户端到达顺序重排。
- `UI-SRC-004`：fresh、backfilling、stale、unauthorized、deleted、error 和 disabled 必须有显式状态。unauthorized 与 deleted 必须隐藏 GitHub-derived body/comments；stale/error 可显示最后成功 projection，但必须标记最后同步时间且不得显示为 fresh。
- `UI-SRC-005`：关闭 macOS 原文窗口不得改变项目 Tab、筛选、滚动或 Peek；关闭 iOS full-screen sheet 后必须恢复原项目上下文。原文窗口不得承担项目切换、任务编辑、评论或 Merge。
- `UI-SRC-006`：键盘路径必须提供 `⌘O` 打开/聚焦当前 source、`⌘⇧O` 显式复制、`Esc` 关闭当前 macOS 原文窗口；Window menu 必须能管理和恢复 modeless windows。

### 7.3 GitHub 导入与项目同步状态

- `UI-GH-IMP-001`：Project Launcher 的 GitHub 导入必须是单一路径的状态流：授权检查、Repository 选择、目标项目确认、binding/回填提交、success/error/retry。macOS 与 iOS compact 共享同一 SwiftUI 实现。
- `UI-GH-IMP-002`：界面必须明确 GitHub 是唯一外部导入源；无 connection 时显示管理员配置缺失，无用户授权时显示 `GitHub 授权需要更新`/`需要 GitHub 用户授权` 和可用的恢复动作，不得展示未经权限交集过滤的私有 Repository。
- `UI-GH-IMP-003`：Project Tab 必须显示 Repository 全名、GitHub source、backfill/fresh/stale/unauthorized/error 状态和 pending checkpoint 数量。Project Launcher 已有项目行与左上角项目切换器必须使用同一 binding 状态。
- `UI-GH-IMP-004`：首次回填中必须显示真实 completed/total checkpoint 进度；stale/error 必须提供立即对账，unauthorized 必须提供重新授权入口。失败项目、binding 或远端内容不得被自动删除。
- `UI-GH-IMP-005`：重复导入同一 Repository 必须聚焦已有项目 Tab；不得新增重复项目、binding 或追踪 Tab。创建新项目与导入到已有项目的选择必须在提交前可见。


### 7.4 交付链路驾驶舱

- `UI-WF-001`：驾驶舱只渲染 presentation boundary 投影的节点状态、事项状态、单一 DRI、平台、门禁、授权动作和证据。节点选择不改变工作流；提供方原文、来源健康状态和生命周期记录在工作区内展示。自动 Discussion 写回只进入最新写回和时间线。
- `UI-WF-002`：macOS 和 iOS 在已选项目中以已注册的 Workflow ID 打开实时驾驶舱；使用同一个 RustClient 会话通过 FFI 读取 WorkflowService。Debug demo 按 `UI-CAP-019` 单独登记；使用独立的内存 fixture，不查询实时工作流、申请授权或写入 GitHub。两种模式不能互相回退。
- `UI-WF-003`：实时动作必须先经服务端 Preview，展示门禁、目标、Baseline 和影响；只有获准预览可让用户显式确认 Execute。提交原样复用已确认预览的 revision、命令 ID 和参数。冲突须刷新并重新预览；提交结果未知时仅允许重试同一命令，不重新生成 ID。写回与转换分别显示，刷新交付状态不得重发 GitHub 写回。
- `UI-WF-004`：只用服务端可见的同绑定、同对象类型/ID 的 provider 投影读取原文；不得把不相关的 Issue 或 PR 猜成工作流来源。区分观察版本与证据引用版本；缺失、过期、权限不足、未授权或未知必须显式显示。历史只展示服务端返回的近期记录，不当作完整审计。
- `UI-WF-005`：仅在 [S3 实现验收](../contracts/workflow-v1.md#64-activation-evidence)合并后，授权 macOS GUI 可接收不可信的命令草稿。独立 GUI 会话要展示 Core 重新计算的权限、门禁、目标、下游影响、Baseline 和预期 Discussion 写回，再请求用户显式确认。不得用草稿、旧 Preview、客户端按钮状态或 Demo fixture 替代可信确认，也不得在 S3 校验失败时回退旧 Execute。取消、权限失效、版本或影响变化须停在预览或要求刷新；命令提交与异步写回状态分别展示。

### 7.5 macOS 工作流仓库绑定 (#304)

- `UI-WF-006`：实时驾驶舱可从当前项目的 Core 导入记录选择仓库与可见 Discussion。预览显示来源版本、新鲜度、当前授权和本地影响；在独立的 macOS 绑定会话中明确确认后才提交。不接受手填仓库名、Discussion ID、Agent 草稿或样例作为绑定来源。已有 v1 实例可在同一工作流上补绑定，不重置历史；驾驶舱区分已核验绑定、未通过 GUI 绑定和未知。
- `UI-WF-007`：提交结果未知时不显示成功，也不生成新命令；只能由原操作者使用原绑定会话恢复同一提交；没有匹配 Core 绑定回执或已封存未提交回执时保留原记录并显示未知，不因 Owner 更换、撤权、预览过期或回执查不到而丢弃。未确认、预览过期和明确拒绝不产生新绑定。#295 单独验收真人确认。

### 7.6 iOS 只读交付链路 (#308)

- `UI-WF-008`：iOS 在已加载项目中提供驾驶舱入口；紧凑布局从项目标题同一行打开；入口的触控区域至少为 44pt，不因按钮改变日期行的基线。iOS Debug 的驾驶舱样例须额外设置 `KSHIFT_WORKFLOW_COCKPIT_DEMO=1`，普通 Planner 样例不显示此入口。读取仅限当前项目内已经注册的 Workflow ID；切换项目不复用之前的选择或结果。读取失败显式报错，不回退到样例。
- `UI-WF-009`：iOS live 只显示模板、实例、继承平台、需求评审矩阵、锁定节点、门禁、Baseline、来源和写回状态。复用 Core 来源读取与权限校验；不提供工作流动作预览、确认、提交（包括 S3）或仓库绑定入口。
- `UI-PIPE-001`：macOS 可从 Work List 的 Discussion、Issue 或 PR 打开统一交付流水线；三者在同一模板上只改变初始定位节点，不得复制三套状态机。
- `UI-PIPE-002`：UI 只渲染 Core 返回的 Stage、Node、规则矩阵、Blocker、Warning、Next Conditions、facts/template/ruleset/result revision 和图隔离。不得在 Swift 层计算 PASS、Compliant、有效阶段或手工改结果。
- `UI-PIPE-003`：节点视图必须同时展示 GitHub surface state 与 Kshift effective state；unknown/stale/truncated 必须明显降级。没有生产能力来源的规则显示 GAP/UNKNOWN，不得隐藏。
- `UI-PIPE-004`：同一 `DeliveryPipelineSnapshot` 的 MCP 只读投影必须与 macOS 显示绑定相同事实、规则和结果版本。UI 和 MCP 的 Blocker/Warning 集合必须一致。
- `UI-PIPE-005`：首版统一流水线不提供规则编辑、豁免批准、节点推进、Merge、发布或 GitHub 写入；Agent 在外部完成写入后，通过新的 fact revision 回到同一视图复算。

- `UI-PIPE-006`：macOS Work List Peek 的交付链路详情必须使用原生 `List` / `Section` / Inspector 式信息结构，内容区使用系统背景和原生分组行/内缩分隔线；禁止在核心内容中使用自定义 `regularMaterial` / `thinMaterial` 卡片底板、渐变、硬描边、嵌套圆角卡片或胶囊状态装饰。材质只能保留在 Peek 头部、模式栏、工具栏等导航/工具层。
- `UI-PIPE-007`：交付链路层级固定为总体状态 → 阶段/节点进度 → 阻断与下一步条件 → 核验明细；使用紧凑的列表行和对齐的标签/值基线，避免重复状态徽章、重复颜色和四角打桩式留白。同一阻断对应的下一步条件在阻断行内合并呈现，不重复堆叠；正常状态使用中性文字/图标，当前与选择态只使用一个系统 Accent，阻断/风险只保留克制的系统语义色；状态不得只靠颜色表达。
- `UI-PIPE-008`：阶段和节点不得使用横向卡片轨道与连接箭头；改为紧凑的纵向原生列表行，显示 ordinal、标题、状态、规则数量及有效/推断文字标识。节点与结果筛选使用原生 Picker 菜单，保留全部既有 accessibility identifier/label/value；阶段/节点选择、筛选、DisclosureGroup 与 44pt 指针热区必须键盘和 VoiceOver 可达。宽屏保持主内容 + 状态侧栏双栏，窄屏与 Peek 回退单栏，侧栏内容和事实/图谱不得因固定最小宽度溢出或被裁切。
- `UI-PIPE-009`：只读事实裁决的全部内容仍来自同一个 `DeliveryPipelineSnapshot`；总体状态、阶段、节点、阻断、下一步条件、规则矩阵、证据、truncated/unknown、权限失败、加载/刷新失败和身份变化必须显式呈现，不得因克制样式隐藏关键事实或引入客户端重算/写入动作。

### 7.7 看板与月历

- `UI-BRD-001`：macOS 看板必须消费当前搜索、筛选和排序后的全部任务，不得只显示选中自然日。固定使用 `待处理 / 进行中 / 受阻 / 已完成` 四个状态列，列顺序不得变化；人员排期继续承担按负责人查看职责。
- `UI-BRD-002`：常规宽度下四列必须在可用内容区内等宽铺满，单列宽度限制在 `220pt` 至 `360pt`；宽度不足时整体横向滚动，每列内部独立纵向滚动。列标题必须同时显示状态图标、文字和任务数。
- `UI-BRD-003`：看板卡片必须显示标题、优先级、负责人和计划日期，使用 `Glass.regular` 原生交互卡面。点击卡片打开任务详情；拖拽卡片到其他状态列必须调用既有 set-status command，失败时不得在本地伪装成功。
- `UI-CAL-001`：月历必须使用按项目时区和系统首日偏好计算的七日列、六行网格，显示相邻月份日期但弱化其层级。任务按计划起止自然日投影为逐日事件 Chip，多日任务在覆盖的每一天可见。
- `UI-CAL-002`：日期格必须直接显示事件 Chip，不得再以“日期数量徽标 + 下方重复选中日列表”作为主要信息结构。日期格最多展示受可用高度约束的事件数，溢出时显示 `+N`。
- `UI-CAL-003`：桌面月历的月份切换和“今天”必须位于唯一 Workspace 工具栏；常规宽度不得在内容区重复绘制第二套月份工具栏。紧凑布局可使用同一组件的内置导航。
- `UI-CAL-004`：点击日期格选择日期，点击事件打开任务详情；拖拽事件到其他日期必须调用既有 move command。今天、选中日、相邻月份和事件状态不得只依赖颜色表达，必须提供 VoiceOver 标签和键盘可达控件。

## 8. 关联合同

UI host 只消费 `kshift-ffi` 的 opaque handle、typed command、bounded snapshot/event 和稳定错误。

- [Protocol Contract](../contracts/protocol-v0.1.md)
- [Delivery Pipeline Contract](../contracts/pipeline-v1.md)
- [`kshift.proto`](../../proto/kshift/v1/kshift.proto)

## 9. 验收入口

- 平台边界：`./scripts/check-platform-boundaries.sh`
- UI capability mapping：`python3 scripts/check_ui_capability_boundaries.py`
- 平台系统分类：`python3 scripts/check_platform_capabilities.py`
- 平台系统分类 fixtures：`python3 scripts/test_check_platform_capabilities.py`
- UI capability fixtures：`python3 scripts/test_check_ui_capability_boundaries.py`
- Swift 测试：`swift test`
- 人员排期单元测试：`swift test --filter PeopleScheduleTests`
- 人员排期证据：[People Schedule Evidence](../evidence/people-schedule/README.md)
- GitHub Source Reader 证据：[Source Reader Evidence](../evidence/source-reader/README.md)
- GitHub 导入、binding 与回填证据：[GitHub Import Evidence](../evidence/issue-252-github-import/README.md)
- macOS/iOS live P0 E2E：`make live-ui-e2e`
- 无障碍证据：[Accessibility Evidence](../evidence/accessibility/README.md)
- 迁移来源：[ADR-0002](../adr/0002-macos-ios-first.md)、[ADR-0003](../adr/0003-native-liquid-glass-boundary.md)、[ADR-0009](../adr/0009-single-day-plan-ui.md)

## 10. 变更和回滚

改变平台范围、共享 UI 入口、Liquid Glass 边界或无障碍门禁时，必须先建立 Research 或 Task Issue。

回滚使用 Git 中上一版 Active Spec。回滚不得恢复第二套 app 入口，也不得静默降低无障碍门禁。
