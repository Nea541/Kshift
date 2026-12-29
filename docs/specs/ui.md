---
slug: /specs/ui
title: KS-UI Kshift 界面与无障碍规范
type: standard
status: active
updated: "2026-12-29"
owner: "@wyz541"
keywords:
  - SwiftUI
  - Liquid Glass
  - 无障碍
  - Workspace
  - 待办
  - 日历
  - 笔记
  - Markdown
description: 定义 Kshift 的平台范围、共享 SwiftUI、本地优先游客与登录同步体验、待办 / 日历 / 笔记三入口、文件式 Markdown 编辑、Workspace 项目 Tabs、Windows gpui、capability 边界、人员排期、Liquid Glass 和无障碍。
---

# KS-UI Kshift 界面与无障碍规范

> 结论：macOS 和 iOS 共享一套 SwiftUI；Windows 使用 Rust 和 gpui，平台差异只进入 adapter。`KshiftRootView` 是唯一 Workspace 入口；日常主导航聚焦待办、日历、笔记三条主线，高级项目管理视图降为次级入口，每个项目 Tab 通过独立会话隔离文档、规划与阅读状态。

## 1. 适用范围

本 Spec 约束平台范围、共享 UI、平台 adapter、待办 / 日历 / 笔记三入口、文件式 Markdown 编辑、Liquid Glass、无障碍、性能、唯一日计划入口和 UI 验收门禁。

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

Board、Calendar 和 People Schedule 的任务状态提示统一对齐 macOS 语义：`todo` 使用 secondary，`inProgress` 使用 blue，`blocked` 使用琥珀/橙色，`done` 使用 green，并保留文字或状态符号；P0/P1/P2 优先级继续使用独立 priority palette。错误/冲突颜色不按任务状态色处理。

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

### 3.0 容器响应式壳层

- `UI-REU-008`：macOS 与 iPadOS 多任务窗口的壳层布局必须由可用容器宽度驱动，不得按设备型号或设备名称推断。iOS 系统明确返回 compact trait（例如 iPhone 横屏或 iPad Split View）时必须保持 mobile，不得因物理宽度超过桌面阈值而变成 desktop；其余场景初始模式为 desktop，容器宽度 `≤768pt` 时进入 mobile，`≥800pt` 时回到 desktop，`769...799pt` 保持当前模式（滞回，防止临界震荡）。mobile 模式向根内容注入 effective compact `horizontalSizeClass` 与 `kshiftAdaptiveLayoutMode = mobile`，desktop 模式注入 regular 与 `desktop`。
- `UI-REU-009`：macOS WindowGroup 不得使用 `940pt` 固定最小宽度阻止缩窗。桌面模式进入 mobile 时，AppKit adapter 必须将窗口内容区切换到标准移动视口 `402×874pt`（屏幕可用高度不足时按可见区域 clamp，并保持窗口完全可见），移动模式最小宽度锁定为 `402pt`。用户仍可把窗口拉宽到 `≥800pt` 返回 desktop，返回时恢复上一次合法桌面内容尺寸；没有记录时回退 `1180×800pt`。禁止在移动模式设置永久 `maxWidth` 阻止返回桌面。
- `UI-REU-010`：模式切换只替换 shell 与 layout mapping，不得重建 `WorkspaceModel`、`AppModel`、`ProjectTabSession`、`WorkListSession` 或数据源，也不得以 `.id(layoutMode)` 重建页面。跨越断点必须保留当前 Workspace/Tab/路由、搜索文本、表单草稿（含 `AppModel.editorDraft`、Project Launcher 输入和任务编辑器所在会话草稿）以及 Work List / Calendar / Board 的滚动锚点；Popover、临时菜单、未固定侧栏与一次性 HUD 允许关闭或重置。
- `UI-REU-011`：mobile 模式映射到共享 SwiftUI 的 compact 壳层：桌面全高侧栏不显示，导航收敛为 Workspace/Project Switcher + 紧凑工具栏或 NavigationStack，必要时使用 Drawer 或 Bottom Tab，工具栏低频操作进入溢出菜单。Project Launcher、Settings、Workspace Management、Work List/Board、Calendar 与 People Schedule 必须使用 compact / 单列 / 卡片回退，不得因 `platform == .macOS` 留在桌面 Project Browser、split Settings、宽表或全高侧栏。窄于阈值的页面不得出现竖排短标签、关键元数据腰斩或不可达的横向滚动。
- `UI-REU-012`：mobile 模式交互遵循触控可发现性：Hover-only 操作必须改为常驻按钮或 Tap 触发，右键上下文动作必须提供显式按钮、溢出菜单或长按替代，高频控件 hit target 至少 `44×44pt`，不得依赖鼠标悬停或微操作。移动模式仍运行在真实平台能力上；App 更新、系统通知、打开系统设置等系统集成必须调用 macOS 真实能力，不得伪装为 iOS 系统服务或改变业务合同。
- `UI-REU-013`：桌面缩窗是可重复的 viewport simulation，验收必须覆盖断点/滞回、标准移动视口切换、文本换行与组件溢出、导航折叠、状态保留、主题、键盘与 AX。它不覆盖真机 iOS 的安全区（刘海/Home 条）、软键盘遮挡、真实触控手势与边缘返回、DPR/GPU 合成路径和 App Lifecycle；这些项目必须单独标记为真机验收，不得以桌面缩窗结果宣称通过。

### 3.0.1 iOS 移动壳层

- `UI-MOB-001`：mobile 模式必须使用独立、完整的 iOS 壳层，而不是缩小版桌面壳层。mobile 中不得渲染桌面 `ProjectTabBar`、`MacWorkspaceShell` 全高 sidebar/titlebar、`macWorkspaceToolbar`、`SummaryStrip`、`NavigationSplitView`、桌面 window toolbar 或连续玻璃胶囊控制组；桌面壳层只在 desktop 模式显示。mobile 与 desktop 继续复用同一 `WorkspaceModel`、`AppModel`、`ProjectTabSession`、`WorkListSession` 和数据投影，不复制业务状态机。
- `UI-MOB-002`：mobile 使用单一顶部 Navigation Bar 与底部 Tab Bar。顶部 Navigation Bar 遵循 iOS 26 的 Liquid Glass 层级，但不得把项目身份包进按钮或整行胶囊：左侧工作区/项目上下文采用单行身份：28pt 彩色圆角方形图标（项目上下文使用项目色、工作区上下文使用工作区色，内含白色 SF Symbol）+ 项目/工作区名 + chevron；不得显示第二行工作区/个人空间/选择项目次级文案，不得包裹底板、描边或胶囊外壳，并保留 44pt 最小热区与完整 AX 描述；右侧只放搜索与一个 Overflow，二者共同收进一个紧凑悬浮 Liquid Glass 胶囊（原生 `.glassEffect` / `GlassEffectContainer`；44–48pt 高、左右 12–16pt 页面边距、不占满行宽），不得重复出现，也不得再生成包裹项目标题的整行胶囊。触发搜索后允许用同一几何的 inline search capsule 替换标准顶栏，保留 magnifyingglass、输入框、clear 与取消；utility surface 的顶部完成栏继续使用悬浮 Liquid Glass 胶囊（完成 + 居中标题）。不得使用全宽 `.bar` 底条、硬质底部分隔线或铺满窗口宽度的白板；不得同时显示两个 Workspace/Project Switcher 或项目 Tab 条。底部导航固定承载四个一级目的地：待办（WorkList）、日历（Calendar）、看板（Board）、排期（PeopleSchedule），并使用 iOS 26 风格紧凑悬浮 Liquid Glass 胶囊（原生 `.glassEffect` / `GlassEffectContainer`；最大宽约 `348pt`、水平 20–24pt 边距、底部安全区 6–8pt、56–60pt 高），不得铺满全宽或退化为桌面 Tab Bar；四项等宽，选中态只使用系统 accent 的轻量内胶囊与图标/文字表达。`PlannerViewMode` 的页面级切换由底部 Tab Bar 唯一表达，各页面不得再重复绘制页面级 view picker。Tab Bar 必须适配底部安全区 Home 指示条；无项目或 utility surface 时隐藏 Tab Bar 并显示移动项目列表。
- `UI-MOB-003`：工作区/项目切换、设置与管理工作区必须使用原生 sheet / NavigationStack：上下文按钮打开一个 grouped `Form`/`List` sheet（工作区列表、项目列表、设置、管理工作区、操作指南、新建工作区）；设置与管理工作区以原生 full-screen/modal NavigationStack 打开并带完成/关闭，不依赖桌面 utility Tab Bar。新建任务与任务详情在 mobile 使用 `.sheet` 大 detent + Navigation Bar Cancel/Save 或 `fullScreenCover`；禁止以桌面 anchored popover 作为 mobile 主编辑器。主创建操作只能出现一次（底部 FAB 或导航栏 `+` 二选一），不得同时出现左上 Tab `+` 与右下 FAB。
- `UI-MOB-004`：mobile 视觉基线使用系统 grouped 语言：页面背景为系统 grouped/window 背景，分区卡片圆角约 `12pt`，内部使用 `0.5pt` inset 分隔线，页面水平边距 `16pt`，分区间距 `12pt`，任务行最小高度 `56pt`，高频目标至少 `44×44pt`。主标题使用 `17pt` semibold、正文 `15–17pt`、次级元数据 `13pt` secondary；内容区、人员区与任务行禁止玻璃底板、彩色渐变、层层嵌套的胶囊、整行高饱和药丸、重复状态文字胶囊和低对比度彩色底上的白字；仅顶部悬浮 Navigation Bar、页面级顶部工具栏/命令工具栏与底部悬浮 Tab Bar 可使用原生 Liquid Glass 胶囊，且不得将玻璃材质用于核心表单、任务行或内容底板；顶部工具栏必须是悬浮胶囊，不得退化为全宽工具条、边框条或硬分隔容器。颜色只表达选中态、主操作、状态和优先级语义；优先级在任务行使用 `3pt` 级 leading 指示条或小圆点，状态使用 SF Symbol；不得在卡片内重复状态文本。
- `UI-MOB-005`：PeopleSchedule mobile 必须参考 TickTick 与 Apple Calendar 的移动日程布局：顶部只有一个紧凑日期导航行（范围标题/日期 Popover 触发器、上一周期、今天、下一周期、原生 presentation Menu），该行必须放在与壳层一致的悬浮 Liquid Glass 胶囊工具栏内，不得使用全宽 `.bar` 或横向分隔条；不使用第二行日期胶囊、周条 chip、SummaryStrip、四项 view picker 或独立排序/筛选工具条。下方使用 iOS 7 日日期条：每列 weekday caption + day number + selected circle + today accent + task dot，选中态只保留一个系统 accent 圆环/填充。内容使用单列分组人员列表：小组 32pt 头像、姓名 `17pt` semibold、角色/任务数 `13pt` secondary、折叠 chevron；任务行是 inset grouped row，左侧状态图标/完成控件，中间 `15–17pt` 标题与 `13pt` 日期/时间元数据，左侧 `3pt`优先级指示，右侧只放必要显式动作，禁止整行彩色胶囊、重复状态 pill 和把日期/标题截断成单字母。点击任务行打开任务详情 sheet；状态控件可直接切换完成或打开原生状态菜单。
- `UI-MOB-006`：Board mobile 必须是单列看板：顶部使用悬浮 Liquid Glass 胶囊包裹的四段 segmented control 切换 `待处理 / 进行中 / 受阻 / 已完成`（保持原生分段语义、44pt 热区与系统 accent 选中态，不嵌套灰色不透明底板），下方只渲染当前状态的单列 inset grouped 任务行；禁止在 402pt 宽度并排挤压多列或使用横向多列卡片。每个任务行遵循 `UI-MOB-004` 基线，不重复显示当前状态标签；空状态使用系统空状态图标 + 一句说明，不生成大块空白卡片。人员/负责人只在多成员项目且非冗余时显示；分组成员身份不得在每张卡片重复。
- `UI-MOB-007`：mobile 待办使用 TickTick 式单列任务信息流：按逾期、今天、明天、本周、以后（或已完成的明确分组）分组，复用同一个任务行基线、inline 搜索、checkbox/状态、日期与优先级细指示；不得渲染桌面 WorkList 的宽表、矩阵、时间线布局切换、重复工具栏或多视图 picker。mobile Calendar 必须保留固定时间 gutter 和水平/垂直时间语义，使用紧凑日期导航 + 原生 presentation Menu；在 402pt 宽度不得发生时辰标签裁切、月网格强制超宽、重复 view picker 或 SummaryStrip。WorkList 与 Calendar 在 mobile 下都只保留一套导航/工具栏。
- `UI-MOB-008`：mobile 搜索在顶部 Navigation Bar 触发后在当前页面显示 iOS 风格 inline search field（magnifyingglass、输入框、clear、取消）；筛选、排序、刷新、操作指南与设置收进一个原生 Overflow Menu / sheet，不在页面内重复放置筛选或排序按钮。所有移动交互遵循触控语义：hover-only 改为 tap 或常驻按钮，右键上下文改为长按/contextMenu + 显式 ellipsis/overflow，底部操作区与 FAB 抬高到 Tab Bar 之上并避开安全区；禁止 hover-only 菜单与 pointer density 泄漏到 mobile。
- `UI-MOB-009`：TickTick 仅作为移动信息架构、日期条、分组列表、底部 Tab/FAB 和轻量任务行的参考；不得复制其品牌色、插画或私有视觉资产。mobile 组件继续使用 SwiftUI 原生 `NavigationStack`、`Form(.grouped)`、`List`/系统控件、SF Symbols 和系统语义色；iOS 真机安全区、软键盘、真实触控手势、DPR/GPU 与 App Lifecycle 的验收边界仍遵循 `UI-REU-013`。
- `UI-MOB-010`：mobile 任务编辑必须使用专用移动端单栈编辑面，不得直接复用桌面 `Form` 行布局或以桌面 anchored popover 承担主编辑。任务标题与 Markdown 描述为一级输入；优先级、状态、负责人、日程、标签、重复、行程、提醒等属性以可用原生 Menu / Sheet / Picker 打开的二级菜单区呈现，既有优先级/状态平铺选择器可保留在属性区内。输入聚焦时必须通过 `safeAreaInset` 或原生键盘 toolbar 在键盘上方显示上下文输入工具栏（macOS 缩窗无键盘时固定于 sheet 底部）：标题聚焦显示优先级/状态/日程/负责人一级快捷菜单与 `…` 二级菜单；描述聚焦显示一级 Markdown 快捷格式与 `…` 二级菜单（删除线、行内代码、有序待办、引用、链接、实时预览/源码切换）。键盘工具栏高度 44–52pt、按钮热区至少 44×44pt，二级菜单使用原生 Menu/Popover/Sheet；不得在移动任务编辑面顶部重复放置桌面静态 Markdown 工具条。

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
- `UI-CAP-017`：`updateToken`、`clearToken` 和 launch-environment session bootstrap 是 `local_utility`；交互式登录、登出、凭证管理、设备撤销和 Keychain 会话必须作为 auth/sync capability 登记后才能暴露给 UI，在 #601 实现并登记前保持 future capability。
- `UI-CAP-018`：Windows 当前缺失的项目切换、task command、GitHub、Plan 和 Settings/Update surface 必须在平台 manifest 中标记为 `not_applicable` 并指向后续 Issue，不得伪造 `ui-map.v1.json` entry。
- `UI-SET-001`：Settings 必须采用参考原生 macOS 设置中心的信息架构：regular horizontal size 使用原生侧栏与详情双栏：独立窗口/Sheet 使用 `NavigationSplitView`，嵌入 `settings` utility Tab 时使用系统 `List(.sidebar)` 与详情分组表单并禁止 `NavigationSplitView` 自动 toolbar/sidebar toggle 覆盖 Workspace Tab Bar；侧栏按「工作」「配置」「其他」分组，包含「更多」「排期」「更新」「外观」「辅助功能」「关于」入口（每项提供稳定 identifier `settings-category-<rawValue>`，选中态由系统 List 表达），默认选中「更多」。详情使用系统 `Form(.grouped)`、`LabeledContent`、`Slider`、`Toggle`（switch）、`Picker`（menu/segmented）和原生按钮；禁止自定义彩色/玻璃卡片、大圆角底板、粗描边、渐变背景或卡片套卡片，使用系统背景、inset 分隔线、系统间距与字号、原生 control size 和单一系统 accent。`更多` 概览页必须以原生列表行呈现分组目标：彩色图标 tile、主标题、次级副标题与 trailing chevron；点击行进入对应详情，macOS 详情工具栏提供返回「更多」的 chevron 按钮；正式应用在 settings utility Tab 中不得显示模态「完成」按钮，仅独立预览或 sheet fallback 可保留。Appearance 子页必须提供语言（跟随系统/简体中文）、主题模式（跟随系统/浅色/深色）与强调色（系统动态/蓝/紫/粉/橙/绿）原生选择行、说明 footer 和系统文本大小提示行，并持久化到客户端偏好；主题、强调色与语言至少作用于 Kshift 根视图。排期页显示人员列宽度、日期列宽度、显示密度及“布局设置按项目保存”说明；辅助功能页只提供打开系统辅助功能设置的 handoff 与说明；关于页显示应用名、版本、Build、当前项目与时区。更新页必须使用原生行控件显示当前版本与 Build、自动检查开关、上次检查时间、当前更新状态（idle / checking / available / downloading / ready / installing / opened / installed / no-update / incompatible / failed）、真实下载进度（字节或百分比）、发布说明入口与当前可执行动作。更新状态必须由应用级 `KshiftUpdateController` 在所有项目 Tab 与 Settings 间共享，禁止由单个项目 `AppModel` 持有易失状态。自动检查发现更新后必须直接在后台下载并验证，且不得以模态弹窗打断用户；自动更新开启时，downloading 状态必须显示进度且不出现手动下载按钮，ready 状态必须明确显示“退出或 60 秒无窗口后自动安装”并提供可选的“立即重启安装”，自然退出或无可见窗口空闲时由平台 quiet install 自动完成替换。已验证的待安装更新必须在重启后恢复 ready 状态与自动安装安排。若当前构建为 Debug / DerivedData / 只读位置或资产不可自替换，ready 状态必须说明无法自动替换并保留安全的手动安装程序或发布页入口，不得误导用户。关闭自动更新必须取消后台下载重试和已安排的自动安装并清理暂存；失败状态提供重试，不兼容状态说明原因，release notes 可访问。侧边栏设置入口可在 available / downloading / ready 时显示克制的状态提示（ready 时 labels 应表达可自动安装），但不得增加高饱和通知胶囊。所有状态使用中文主文案和系统语义图标，不只靠颜色；iOS 必须使用“前往 App Store / TestFlight”语义，不得伪造客户端内安装。compact horizontal size 回退为原生 `NavigationStack` 列表导航并复用同一组详情内容；所有可交互控件 AX 命中区域至少 `20×20pt`；Light / Dark / Accessibility 3 与窄屏下不得裁切、重叠或产生重复 AX identifier Settings 必须通过 `UI-WS-028` 定义的 workspace-scoped `settings` utility Tab 打开或激活，正式应用入口不得使用 sheet/popover；嵌入 Tab 时必须填充页面内容区，不出现弹层尺寸、遮罩或重复标题栏。
- `UI-CAP-019`：debug/evidence harness 不进入 product UI capability；其路径必须登记在平台 manifest 的 `excluded_product_surfaces`，且不得与 UI mapping 或 UI exception 重叠。

## 4. Workspace 与唯一规划 UI

> 术语：本节中的 **Workspace（工作区）** 指服务端一级租户边界；`WorkspaceModel` 是现有 SwiftUI Shell 状态模型，负责加载 Workspace 列表、切换当前 Workspace 并隔离项目 Tab。实现中可以保留现有类型名，但不得把客户端 Shell 状态误当作服务端 Workspace 权限。

- macOS 和 iOS app 只组合 `KshiftRootView`。
- `WorkspaceModel` 是 `KshiftRootView` 的 Workspace 状态模型；每个 `ProjectTabSession` 持有一个独立 `AppModel`。
- 禁止恢复 `KshiftDayPlanFeatureView` 或其专用模型、组件、映射和测试。
- `KshiftPresentation` 的平台 capability 类型保持可用。
- `KshiftFFI` 的 Rust C ABI wrapper 保持可用。
- 原型源码只从 Git 提交 `84a8d1d` 追溯。
- 后续需要拆分 `KshiftRootView` 时，创建内部 feature slice。禁止恢复第二套 app 入口。
- `UI-EDIT-001`：Click a schedule task bar, board task card or compact task row, or a calendar time block / all-day event chip to open an anchored quick-edit Popover. The Popover must anchor to the clicked event bounds (or the initiating control for a menu action); calendar event clicks must not open the task-detail Sheet. Task-card and calendar-context edit actions use the same Popover. Quick edit does not write root `editorDraft` or open the task-detail Sheet. Use the explicit details menu action, Details button, or accessibility Details action to open the full task-detail Sheet. New-task and quick-edit Popovers and the Task Editor Sheet share the same HIG grouped form and expose a native `简约 / 详情` segmented mode control. `简约` is the narrow default for daily todos and quick capture: keep the borderless title field followed by a compact Markdown description input with the Markdown formatting toolbar visible, then the priority row, status row, assignee/schedule rows, and native tags row in one scrollable form. The preview header may be hidden in simple mode to preserve vertical space; the formatting toolbar must not be hidden. `详情` widens the editor for Markdown authoring and shows the shared Markdown workspace with header, formatting toolbar, and a large editing viewport while keeping all metadata rows below. Switching modes must preserve the same draft. Tags must use a native menu-style row (leading indicator, selected-tag summary, trailing `chevron.up.chevron.down`) that opens a native popover with checkmark multi-selection and a new-tag field; custom colored capsules or an inline tag input must not be the primary tag row. The tag summary must render every complete `#tag` that fits in the available row width and collapse only when the complete set does not fit; overflow must preserve the largest fitting complete prefix and append one `+N` remaining count, without truncating or wrapping individual tag text. Re-evaluate the visible count when editor mode or window width changes; accessibility value/help must retain the full tag list. Keep Cancel and Save in the fixed footer without a task-version label. The shared schedule area must use the Apple Calendar event inspector controls: a native `全天` checkbox on macOS (system toggle on iOS), plus start and end controls. In regular width (non-compact, non-Accessibility), both `简约` and `详情` render the all-day toggle and start/end controls on one shared horizontal row without visible `开始` / `结束` text labels. Timed rows place a read-only compact duration marker such as `30m`, `1h`, or `1h30m` between the start and end times; all-day rows separate the start and end dates with a quiet directional separator. In compact width or Accessibility fallback they remain three labeled rows. When `全天` is on, show date controls only; when it is off, each start and end shows a date button that opens a native graphical calendar Popover plus a native time dropdown Menu with 24-hour `HH:mm` values at 15-minute steps; the menu must prioritize the current value at the top instead of always starting from `00:00`; end-time menu rows display only the target clock time in `HH:mm` format and must not append or repeat duration text such as `· 1h30m`; accessibility values still keep the full Chinese duration; each control keeps its existing accessibility identifier and label. It must not show `日期段落` / `小时段落` rows, a `不指定 / 时间块` mode picker, an editable `工时` / `小时 / 天` control, or a separate duration Stepper. The Task editor form (both Popover and Sheet) must not render an inline `最近历史` section or `task-detail-history-summary`; complete history remains accessible only through the explicit `历史` action / Task History popover in the regular Sheet.



### 4.1 Workspace 上下文与成员管理

- `UI-WS-012`：Workspace Switcher 必须在 macOS Full-Height Sidebar 与 iOS/iPadOS regular Sidebar 顶部（titlebar/sidebar-toggle 行下方）作为唯一顶层工作区/项目入口显示，禁止在其下或 titlebar 并列/堆叠 `ProjectSwitcher`；iOS compact 在项目标题区域显示当前 Workspace 与 compact 项目入口；Windows gpui 在项目导航入口显示等价 Switcher。macOS/iOS 共享 Workspace Switcher 必须是 44pt 单行可访问控件：色点 + Workspace 名称 + chevron；触发器可见内容不得追加“个人 · 所有者”“个人 · 兼容模式”等类型/角色次级描述，菜单项只显示色点、Workspace 名称与当前 checkmark；personal/team 类型与角色语义仍必须保留在 AX label/value 和管理工作区页面，不得仅依赖颜色表达。菜单中个人 Workspace 固定置顶，其后按名称稳定列出团队 Workspace，当前项带 checkmark 与 AX `已激活`。菜单底部提供“新建工作区…”与“管理工作区…”入口；identifier 为 `workspace-switcher`，菜单为 `workspace-switcher-menu`。 菜单中的“管理工作区…”入口必须关闭菜单并打开或激活当前 Workspace 的 `workspaceManagement` utility Tab，不得以 sheet 呈现。
- `UI-WS-013`：客户端启动/重连先调用服务端 Workspace 列表；若没有有效的已保存 Workspace 选择，或保存的 Workspace 不再可访问，则必须选中置顶的个人 Workspace。用户主动选择按已认证 `actorID` 持久化并恢复（本地偏好本身按设备隔离）；加载/切换期间显示当前 Workspace 作用域内的明确 loading 状态，不得短暂展示上一个 Workspace 的项目或任务。
- `UI-WS-014`：切换 Workspace 必须原子替换可见项目列表、项目 Tab 集、当前项目、ProjectSwitcher、项目启动器搜索结果与筛选上下文；每个 Workspace 维护自己的项目 Tab、utility Tab/selected project/滚动与搜索恢复键（`workspaceID + tabID + projectID`），切换到目标 Workspace 时恢复其上下文而不是混用旧上下文。旧 Workspace 的 watch/subscription 必须取消；加载目标 Workspace 前旧任务/项目不得继续可见。存在未保存草稿时必须保留在原 Workspace 的 Tab 分区或显式确认，禁止静默丢失。
- `UI-WS-015`：Workspace 管理界面必须在当前 Workspace 的 `workspaceManagement` utility Tab（identifier `workspace-tab-management`）中呈现，不得使用 sheet/popover 或模态“完成”工具栏；界面必须使用 HIG 原生 grouped `List` / `Form` / `Section`，不得使用大圆角悬浮卡片、彩底毛玻璃或双层套壳。General 必须使用可见、可键盘操作的原生 `TextField`（`workspace-name-field`）与带色点预览的命名颜色 `Picker`（`workspace-color-picker`，至少蓝/紫/粉/橙/绿/石墨与当前颜色）；Owner/Admin 可编辑时「保存更改」（`workspace-save-general`）与「撤销」（`workspace-cancel-general`）始终可见，未修改或保存中时禁用。Members 必须包含成员列表（`workspace-members-list`）、原生邀请角色 `Picker`（`workspace-invite-role`）、生成链接按钮（`workspace-invite-create`）、一次性链接结果（`workspace-invite-link-result`）及复制/系统分享（`workspace-invite-copy` / `workspace-invite-share`）、待接受/过期/撤销链接列表（`workspace-invite-list`、`workspace-invite-revoke-<id>`）和既有角色/移除控件（`workspace-member-role-*`、`workspace-member-remove-*`）；不得显示联网用户搜索、联系人/Apple ID 检索或候选直接添加主路径。Permissions 只读角色能力矩阵与项目角色摘要（`workspace-permissions-matrix`）继续保留。不提供 Workspace 删除、所有权转移或跨 Workspace 项目移动控件。
- `UI-WS-016`：Workspace 管理操作必须反映服务端权威角色：Owner 可编辑 General/Members 并按既有矩阵管理 Owner/Admin/Member/Guest；Admin 可编辑 General、创建/管理项目并生成/撤销 Member/Guest 邀请链接，但不能修改 Owner/Admin。Member/Guest 进入只读状态，显示 `只读` 语义文本与 `workspace-readonly-banner`，只展示 General 元数据、当前角色和自身 Permissions 摘要，Members 目录必须显示“仅所有者/管理员可查看成员”而不是空列表，不得显示可执行但会被服务端拒绝的假入口。个人 Workspace 仅 Owner 可改名称/颜色；成员区必须说明个人空间仅本人使用、不伪造成员或本地邀请，并提供可执行 CTA：若存在当前用户为 Owner/Admin 的团队 Workspace，显示「打开 <团队名> 并邀请成员」主入口（多个时使用原生 Menu 选择），否则/同时提供「新建团队工作区…」；团队切换或创建成功后必须打开该团队的 `workspaceManagement` utility Tab。团队邀请 composer 只允许选择角色并生成 7 天、单次、可撤销链接；生成响应中的原始链接仅在创建时展示一次，复制/系统分享不发送邮件；列表只显示服务端权威状态，撤销、过期、已接受、权限不足、版本冲突和空态显示明确中文状态，禁止本地伪造成功或把旧 `workspace.member.upsert` 作为 UI 邀请主路径。角色标签使用中文「所有者 / 管理员 / 成员 / 访客」并以文字/SF Symbols 辅助，禁止仅用饱和色胶囊表达。移除成员必须先显示确认；最后 Owner、活跃任务指派阻止移除、权限不足与服务端冲突必须显示明确中文错误并保持界面未伪装成功。
- `UI-WS-017`：新建团队 Workspace 通过 Switcher 的“新建工作区…”或 Management Tab 的个人空间 CTA 打开原生 sheet/sheet-size 紧凑表单，只包含名称、颜色与创建动作；提交前校验名称 1–120 与合法 `#RRGGBB`，提交调用服务端 typed command 并等待权威结果；成功后将新 Workspace 加入列表并切换为当前 Workspace，创建者成为 Owner；从 Management Tab CTA 创建时，切换成功后自动打开新 Workspace 的 `workspaceManagement` utility Tab；失败保留草稿并显示可恢复错误，不得先在本地伪造成功 Workspace。个人 Workspace 不可删除；团队 Workspace 不可在管理面删除。
- `UI-WS-018`：ProjectSwitcher、Project Launcher、项目新建与 GitHub 导入必须显式绑定当前 Workspace：项目列表/搜索结果只包含当前 Workspace；新项目创建命令携带 `workspace_id`；GitHub 导入只展示当前 Workspace 可见项目并能绑定到当前 Workspace 的项目。Workspace Owner/Admin 未成为 ProjectMember 时，项目行只能显示“未加入项目”与由服务端允许的加入/成员配置入口，不得展示任务/GitHub 内容；成员配置入口以 Workspace 成员目录为候选并调用服务端 typed command；`GetProjectSnapshot` 权限失败必须显示服务端拒绝与恢复动作。个人 Workspace 可保存仅自己可见的项目。
- `UI-WS-019`：macOS Sidebar、iOS 项目入口/标题与 Windows gpui Workspace Switcher/管理面必须在 Light、Dark、Accessibility 3 下可读、无裁切、可键盘操作；角色、成员状态、当前 Workspace 与读/写能力不得仅依赖颜色。删除/添加/角色变更、Workspace 切换、创建/管理入口必须保留唯一 AX identifier/label/value；macOS 标准指针热区不小于 `32×32pt`，iOS 触控热区不小于 `44×44pt`，命中区域与视觉符号居中。
- `UI-WS-020`：服务端撤销 Workspace 访问、降级角色、返回 `permission_denied` 或移除成员后，客户端必须立即停止/清除旧 Workspace 的任务、项目、GitHub projection 与订阅，取消旧选择并把当前上下文退到仍可访问的个人 Workspace；无可用 Workspace 时显示非阻塞权限/恢复入口与 Workspace 切换器，不得继续渲染陈旧任务或把旧角色显示为可写。
- `UI-WS-021`：Regular macOS launcher Tab 必须使用“全高 Sidebar + 单一聚焦内容”的 Apple 原生项目浏览器：Sidebar 在 Workspace Switcher 下只保留工作区导航或非项目状态提示，禁止承载项目搜索、项目列表、项目行、选中态以及「新建项目…」「从 GitHub 导入…」入口；主内容区只显示当前选中项目的聚焦 Welcome/Overview（居中图标、标题、副标题、唯一主操作、紧凑项目信息 Grid），或在无可访问项目时提供创建/导入恢复路径，不出现第二列项目列表或三栏拓扑。项目打开、搜索、新建与 GitHub 导入必须由右侧 workspace titlebar 的 `ProjectTabBar`（当前项目 Tab 与 `new-project-tab` `+`）打开同一紧凑单列 `ProjectLauncherView` 承载，允许在当前 Workspace 内打开/切换项目、在新 Tab 打开、创建项目与导入 GitHub，并保留受限项目、空工作区与搜索无结果恢复路径；Regular macOS titlebar 与 Sidebar 不得再渲染 `ProjectSwitcher` / `project-switcher`。个人空间未选择工作视图时，主内容区显示当前个人项目 Overview；选定个人工作视图后按 `UI-WS-022` 复用同一项目工作视图模板，只将数据源替换为个人 Workspace 的只读跨项目汇总，不得继续占用项目 Overview、打开项目 Tab 或替换为独立的个人列表模板。项目 Tab 继续由右侧 `ProjectTabBar` 承载多开与切换；`project-launcher`、`project-search`、`launcher-project-*`、`launcher-open-project`、`create-project-*`、`project-launcher-workspace-context` 等 AX identifier 保持唯一。
- `UI-WS-022`：个人 Workspace 必须在 macOS Full-Height Sidebar、launcher 与 non-ready shell 中始终显示 Workspace Switcher、工作视图与个人设置入口：工作视图复用 `PlannerViewMode` 的顺序、图标和 `sidebar-view-mode-<rawValue>` identifier，选中态沿用全圆角浅填充胶囊；Sidebar 不得显示项目分组、项目行、项目空态、「打开项目启动器…」或任何 `personal-project-*` 控件，项目入口统一由 titlebar 的 `ProjectTabBar`（`new-project-tab` `+`）与项目启动器提供，不渲染 `ProjectSwitcher`。个人空间默认落地必须是个人空间主页或 launcher，不得自动创建、打开或激活项目 Tab；v0.5.0 持久化的个人空间单一项目 Tab 必须在首次加载时迁移为保留但未激活，并激活个人空间主页。点击工作视图不得创建、打开或切换项目 Tab：当前已有就绪个人项目 Tab 时仅修改该活动项目的 `viewMode`；当前为个人空间主页、launcher、restricted、unavailable 或 failed 时记录当前个人工作视图模式，并在主内容区用对应 `personal-work-view-<mode>` 宿主替换项目启动器 Overview。该宿主必须复用具体项目工作视图的同一模板与真实组件：同一 `MacWorkspaceShell` / `PlannerView` 顶部工具栏、同一 `BoardView` / `WorkListView` / `PeopleScheduleView` / `CalendarView` 内容插槽、同一视图/日期/筛选/排序/日历/排期控制，并保留 `board-view`、`work-list-view`、`calendar-view` 等既有内容 identifier；不得新建第二套列表、卡片或标题栏视觉模板。个人空间与具体项目的差异只能体现在数据源与权限语义：按需读取当前 Workspace 可访问个人项目的权威快照并做只读跨项目汇总，项目级新建、编辑、删除、拖拽、状态写入、项目审计、计划深度与 GitHub 写入入口必须隐藏或禁用，加载、空态与失败提示只能作为同一模板内的非阻塞状态条出现；不得新增跨项目写入或改变 Task/Note 的项目归属。详情必须覆盖加载中、无项目、无任务、全部失败、部分项目失败与显式刷新；部分失败保留成功项目数据并显示可恢复提示，切换 Workspace 或权限撤销时立即清空旧快照、错误与加载状态。用户显式点击项目切换列表或启动器中的项目后仍打开该项目并应用当前选定的个人工作视图模式。用户显式从启动器查看受限项目时仍显示原始权限拒绝与恢复动作。个人空间与团队空间隔离，团队 Workspace 非 launcher 状态继续使用既有「固定导航 / 当前团队」Sidebar；团队 launcher 状态只显示 Workspace Switcher 与非项目状态提示。
- `UI-WS-023`：个人设置入口固定位于个人 Workspace Sidebar 底部，包含当前用户头像/名称、可见文字「个人设置」与 gear 图标，使用稳定 identifier `settings-button` 和 AX label「个人设置」，macOS pointer target 不小于 `32×32pt`、iOS 触控 target 不小于 `44×44pt`。打开或激活当前 Workspace 的 `settings` utility Tab（identifier `workspace-tab-settings`），在页面内呈现原生 `KshiftAppSettingsView` 的 workspace 上下文，不得使用 sheet：窗口/导航标题为「个人设置」；More 概览显示当前个人空间名称、当前角色与「管理个人空间…」入口，该入口打开或激活 `workspaceManagement` utility Tab 而非嵌套 sheet；没有活动项目时排期布局页显示项目级说明而非空控件或崩溃；About 显示当前空间、类型、时区、应用版本与 Build；Appearance、Updates、Accessibility 保持可用；Light / Dark / Accessibility 3 与窄屏不得裁切或出现重复 AX identifier。
- `UI-WS-024`：本地设备在该 `actorID` 下尚无完成记录，且 bootstrap 选中可编辑的个人 Workspace 时，`KshiftRootView` 必须先呈现全窗口原生「个人空间设置」引导，而不是短暂闪出项目主页或空项目页。引导使用系统背景和原生 grouped `Form` / `Section` / `LabeledContent` / `TextField` / `Picker`，禁止装饰性渐变、玻璃卡片、营销插画或自定义胶囊。内容只聚焦三项：预填当前权威名称的「个人空间名称」输入（规范化后 1–120 字符）、默认包含蓝 / 紫 / 粉 / 橙 / 绿 / 石墨色板的「标识颜色」菜单 Picker、以及「外观主题」选择（跟随系统 / 浅色 / 深色，写入既有 `KshiftAppearancePreferences.themeModeKey`）；页脚说明之后可在个人设置中修改，不出现账号、登录、成员、项目、同步或权限配置。主操作「开始使用」在名称和颜色有变化时调用既有 `ExecuteWorkspaceCommand.updateWorkspace`，仅在权威成功后写入本机完成态并进入主页；未修改默认值时无需发送无意义写命令即可完成。次操作「稍后设置」不修改 Workspace，只写入本机完成态并进入默认个人空间主页。非法输入或服务端失败必须保持引导打开、保留草稿和主题选择、显示可恢复中文错误且不得写入完成态或伪装成功。完成态由设备本地 `WorkspaceOnboardingStore` 按 `actorID` 隔离持久化，下一次启动及切换 Workspace 不再重复出现；全新安装、重置后的 defaults suite 或不同 actor 独立重新判断。团队 Workspace、legacy/不可编辑个人 Workspace、无 Workspace 或 bootstrap 失败时不得展示该引导或误写完成态。macOS 与 iPadOS regular 使用居中的原生分组表单，iPhone compact 使用全屏自适应表单；所有按钮使用标准 control size，标题、说明、输入、Picker、主次操作和错误区提供稳定且唯一的 AX identifier/label/value（`personal-onboarding`、`personal-onboarding-name`、`personal-onboarding-color`、`personal-onboarding-theme`、`personal-onboarding-submit`、`personal-onboarding-skip`、`personal-onboarding-error`），在 Light / Dark / Accessibility 3、1142 与 940 宽度下无裁切、重叠或仅靠颜色表达。完成后输入焦点进入当前个人空间主页，不从引导创建项目或自动打开项目 Tab。
- `UI-WS-025`：个人 Workspace 名称以服务端权威值为唯一显示来源；完成引导或管理工作区的名称更新后，Workspace Switcher、个人空间主页 Tab 标题、macOS titlebar 状态与 Settings 的名称行必须立即同步到新名称，不得继续硬编码「个人空间」。仅当尚无当前 Workspace 或名称为空时允许使用本地化回退文案；回退不得覆盖或延长已存在的权威名称，也不得在切换 Workspace 时短暂显示上一个 Workspace 的名称。
- `UI-WS-026`：个人 Workspace 在首次设置引导完成或跳过后、以及既有用户尚无本机 guide 完成记录时，必须自动呈现一次 Notion 式「快速上手 Kshift」原生 Popover；不得阻塞或覆盖主页面，用户可点击外部或「完成」关闭，之后仅通过工具栏 `workspace-guide-button`（`?`）手动重开。按钮与 Popover 使用稳定 identifier `workspace-guide-button`、`workspace-guide-popover`、`workspace-guide-progress`、`workspace-guide-topic-<rawValue>`、`workspace-guide-checkbox-<rawValue>`、`workspace-guide-action-<rawValue>` 与 `workspace-guide-dismiss`。Popover 使用系统背景、纯文本层级、Divider、ProgressView、原生按钮与圆形完成符号，不出现渐变、玻璃卡片、营销插画或强制全屏遮罩。清单固定为 5 个主题，顺序与可观察语义如下：`switchViews`「切换工作视图」说明左侧人员排期、工作列表、看板、日历共用同一份数据；`openProject`「打开或新建项目」说明顶部 `+` 打开项目启动器并选择已有项目、新建项目或导入 GitHub；`createTodo`「创建一个 Todo」说明在具体项目内点击 `+`，填写标题和 Markdown 描述后保存；`completeTodo`「完成 Todo」说明打开具体项目后点击看板卡片左侧圆圈完成，再次点击恢复为待处理，也可在任务详情修改状态，个人空间聚合视图为只读不得暗示可直接写入；`quickEdit`「快速编辑与详情」说明点击任务卡片、工作列表行或日历事件可打开快速编辑/预览，完整 Markdown、时间与提醒在详情中编辑。顶部显示「快速上手 Kshift」、`已完成 n/5` 文案与系统 ProgressView；每行提供可切换的圆形 Checkbox，完成后显示系统绿色 checkmark 与 strikethrough，并保留可读 AX label/value。主题动作必须按上下文路由：切换视图打开工作列表；打开项目显示项目启动器并清理个人聚合临时模式；新建任务在可写项目打开新建任务编辑器，否则先进入项目启动器；完成 Todo 在可写项目切换看板，个人聚合只进入项目启动器。主题只可在真实操作成功或手动勾选后完成：打开项目成功打勾 `openProject`，实际切换视图打勾 `switchViews`，`saveTask` 新建成功打勾 `createTodo`（取消、校验失败或保存失败不得打勾），`toggleDone` 从未完成变为已完成成功后打勾 `completeTodo`（恢复待处理不得倒扣），选择任务行或打开快速编辑打勾 `quickEdit`。关闭 Popover 后将本机 seen 状态写入并按 `actorID` 隔离，不自动再次出现但保留各主题完成进度；手动从 `?` 重开必须继续显示当前进度。自动化 Demo / UI 状态重置默认抑制自动弹出与提示条，`KSHIFT_WORKSPACE_GUIDE=1` 显式用于验收；正常首次安装不设置该变量时按本地记录自动展示。
- `UI-WS-027`：个人空间主页/项目启动器、个人聚合工作视图与具体项目工作视图必须提供可关闭的上下文操作提示条；提示条置于工具栏/聚合状态条之后、主体内容之前，使用系统背景与底部 Divider，不使用玻璃卡片或重描边。提示条稳定 identifier 为 `workspace-guide-tip-<surface.rawValue>`、`workspace-guide-tip-title` 与 `workspace-guide-tip-dismiss`，必要时提供 `workspace-guide-tip-action`；同一时刻仅显示当前 workspace + 当前视图对应的一条提示，切换 Workspace / 项目 / 视图后必须立即替换或隐藏，禁止残留上一上下文。`personalLauncher` 说明选择项目或顶部 `+` 新建项目后，左侧工作视图用于后续 Todo 操作；`personalAggregateBoard` 必须明确「这里是个人项目的只读汇总，打开具体项目后在看板卡片左侧点击圆圈完成 Todo」，不得暗示聚合卡片可直接写入；`personalAggregateWorkList`、`personalAggregateCalendar` 与 `personalAggregatePeopleSchedule` 说明只读汇总并指引打开具体项目修改；`projectBoard` 说明点击卡片左侧圆圈完成、再点一次恢复待处理、点击卡片打开快速编辑；`projectWorkList` 说明选择任务行查看详情、在详情修改状态、顶部 `+` 新建及 `⌘F` 搜索；`projectCalendar` 说明双击空白时间格新建时间块、单击空白不创建、点击事件快速编辑；`projectPeopleSchedule` 说明点击任务条快速编辑与切换日 / 三日 / 周 / 月。当 guide Popover 正在显示时提示条必须隐藏以避免重复；用户关闭某 surface 提示后写入本机并按 `actorID` + surface 隔离，同一 actor 再次进入不再显示，但不同 actor 或清除本地偏好后仍独立显示。提示条在 Light / Dark / Accessibility 3、1142/940 与 compact 布局下必须完整换行、不裁切关键动作说明、不遮挡工具栏或主内容焦点，所有按钮满足平台最小命中区域且不产生重复 AX identifier。
- `UI-WS-028`：正式应用的「设置」与「管理工作区」必须作为当前 Workspace 内页面级 utility Tab 打开：`WorkspaceUtilityTabKind` 至少包含 `settings` 与 `workspaceManagement`；每个 Workspace 每种 utility Tab 最多一个，重复触发入口只激活已有 Tab；Tab 与项目 Tab 共用统一 `ProjectTabBar`/Workspace shell，顺序、关闭与恢复均按 Workspace 隔离。utility Tab 不绑定项目、不创建 `AppModel`、不进入项目加载/权限/草稿路径，激活时保持当前 Workspace 的侧栏与 shell 上下文；点击项目、个人工作视图、新建/打开项目或项目启动器动作必须切回或新建内容 Tab，禁止把 utility Tab 原地绑定成项目。utility Tab 使用 SF Symbol、标题、选中态、关闭 x 与唯一 AX identifier `workspace-tab-settings` / `workspace-tab-management`；`settings` Tab 标题在 personal Workspace 为「个人设置」、team 为「设置」；关闭 utility Tab 仅移除 UI 会话并回到相邻项目/launcher Tab，全部 Tab 关闭时回退项目 launcher。版本化 `WorkspaceTabRecord` 必须可选保存 `utilityKind` 并对旧记录缺省 `nil` 保持向后兼容；重启、切换 Workspace 与旧版本迁移不得丢失或混用项目 Tab。设置页的「管理个人空间…/管理工作区…」入口只激活或创建 `workspaceManagement` Tab，禁止嵌套 sheet。utility Tab 内容必须复用现有 `KshiftAppSettingsView` / `WorkspaceManagementView`，以 `embeddedInTab` 模式填充内容区，隐藏模态“完成”工具栏、弹层尺寸与遮罩；sheet fallback 仅用于独立视觉夹具或预览。
- `UI-WS-029`：邀请接受界面必须处理深链/通用链接、取消、过期、撤销、已接受、网络失败和未登录状态：未登录时显示邀请说明与原生「通过 Apple 登录」（`sign-in-with-apple`），使用 AuthenticationServices 原生 Sign in with Apple；登录成功后显示目标团队与角色、明确「接受邀请」按钮（`workspace-invite-accept`）和可取消结果。接受只调用服务端权威命令，成功后切换到目标 Workspace 并打开团队上下文；失败保留邀请上下文、不泄露 token/邮箱/其他 Workspace 信息。原始邀请 token 仅在创建时显示/复制/分享，不进入日志、分析、崩溃报告或长期明文存储；Apple Private Relay 不显示为错误，账号关联冲突显示可恢复冲突状态。



### 4.1.1 任务循环、路程时间与提醒

- `UI-RM-001`：任务编辑器的排期 Section 在排期行之后、标签行之前提供「重复 / 路程时间 / 提醒」Calendar 选项组。Regular 宽度下三者必须使用紧凑的 intrinsic-width 单行原生 Menu（不得把三项强行拉成等宽三列），细竖线以 6pt 左右留白分隔；未设置时三项摘要统一显示 `无`，图标为 secondary；已设置时显示 accent 激活图标与已选摘要。每个下拉必须包含默认预设与 `自定义…`，使用原生 checkmark/分隔线，不得改成彩色胶囊：Repeat `无 / 每天 / 每周 / 每月 / 每年 / 自定义…`（`arrow.2.squarepath`，AX `task-repeat`）；Travel Time `无 / 5 分钟 / 15 分钟 / 30 分钟 / 1 小时 / 2 小时 / 自定义…`（`car` / `car.fill`，AX `task-travel-time`）；Alert `无 / 开始时 / 提前 5 分钟 / 提前 15 分钟 / 提前 30 分钟 / 提前 1 小时 / 提前 2 小时 / 提前 1 天 / 自定义…`（`bell` / `bell.fill`，AX `task-reminder`）。自定义编辑通过原生 Popover/紧凑表单完成：Repeat 编辑每 1–99 天/周/月/年（N=1 保存为预设），Travel 编辑 5–1440 分钟（5 分钟步进），Alert 编辑 0–10080 分钟（5 分钟步进）；无效值不得提交并显示可恢复错误。compact 与 Accessibility 回退为三个带标签的独立行，所有模式使用 label/value 且不裁切。
- `UI-RM-002`：当用户保存带 Alert 或 Travel Time 的任务时，macOS / iOS 请求本地通知授权，并为未完成任务分别调度提醒（事件锚点减 `reminder_minutes_before`）与出发提醒（同一事件锚点减 `travel_minutes_before`）；同一任务重复同步不得产生重复 pending notification。修改字段、关闭字段、完成任务或删除任务后必须清理对应旧 pending；授权拒绝或投递失败不得伪装成功，也不得移除或篡改权威字段。
- `UI-TR-001`：日/三日/周时间轴为带 `time_block` 且 `travel_minutes_before > 0` 的任务在事件开始前绘制独立行程时间块：范围 `[start_minute - travel_minutes_before, start_minute)`，跨午夜截断到当天 00:00；块与事件同 lane、位于事件下层、不改变事件时间块/优先级/状态，使用克制的 accent 或中性色填充、斜线纹理与虚线轮廓、`car.fill` 与 `行程 N 分钟` 摘要，空间不足时可收为图标/紧凑时长但不得裁断。行程块不可阻挡任务点击；任务 AX label/value 必须包含行程摘要且不新增重复 AX identifier。月视图 chip、列表行和全天 chip 为带行程任务显示紧凑 `car.fill` + 时长徽标；日视图事件检查器显示 `行程 / 提前 N 分钟` 行；Light/Dark/Accessibility 3 下保持可读。
- `QA-UI-032`：Repeat / Travel Time / Alert 与行程时间块必须通过合同/迁移/跨适配器测试、`TaskReminderPolicy` / `TaskTravelPolicy` 时间计算与循环日期单测、SwiftUI 结构测试、Light/Dark/Accessibility 3 视觉夹具和真实 App AX audit：验证紧凑单行、默认 `无`、原生菜单 checkmark、预设与自定义编辑 Popover、重复/路程/提醒范围校验与 N=1 规范化、saving/reopen/clear round-trip、循环下一实例与防重复、pending 同步与清理、timed 前置行程块与月/列表徽标、AX label/value、无重复 AX identifier、无裁切。
- `QA-UI-033`：Obsidian 式 Markdown Live Preview 写作逻辑必须通过 parser / marker-visibility / checkbox round-trip / list-editing / toolbar-insertion 单元测试、ToolbarComposition 与 TaskEditor save/reopen 集成测试、Light/Dark/Accessibility 3 视觉夹具及真实 App Before/After 与 AX audit：验证文本/selection 变化后一帧内即时呈现、字符不变时 attribute-only 刷新与 Cmd+Z / Shift+Cmd+Z source+selection 往返、非活动 TODO 行显示未完成/已完成 checkbox 且活动行显露原始标记、`*`/`+`/`-` 与 `[x]`/`[X]` 源字符串无损往返、无序/有序/待办/有序待办/引用 Enter 续行与编号递增、空项 Enter 退出以及 Backspace 移除完整前缀、工具栏空文档/空行/选区插入与取消无额外换行或 `- []` 孤立标记。

### 4.2 Workspace 项目 Tab

- `UI-WS-001`：`KshiftRootView` 必须渲染项目级 Top Tabs；每个项目 Tab 固定绑定一个项目，不能把项目 Tab 当作跨项目页面导航。utility Tab（设置、管理工作区）只绑定当前 Workspace、不绑定项目，也不得被项目操作原地转换为项目 Tab。个人空间主页 launcher Tab 不绑定项目，在用户选定个人工作视图时可作为只读个人聚合详情的宿主，但不得承载跨项目写入或混用多个项目的命令 revision。
- `UI-WS-002`：同一项目默认最多存在一个项目 Tab。再次打开已打开项目必须激活已有 Tab，不得创建重复追踪上下文。
- `UI-WS-003`：每个项目 Tab 必须以 versioned local preferences、按 `workspaceID + tabID + projectID` 独立保存当前视图、搜索、筛选、排序、选中事项、Peek、按布局的稳定滚动锚点和未提交编辑草稿。切换 Tab 或应用重启后必须恢复有效状态，并把真实 SwiftUI 滚动容器定位到保存锚点；仅保存模型字段不算恢复。状态不得写入另一个项目。
- `UI-WS-004`：iOS compact 项目标题必须提供 ProjectSwitcher；Regular macOS Full-Height Sidebar 与 iOS/iPadOS regular Sidebar 顶部不得再渲染 ProjectSwitcher，左侧 Workspace Switcher 即唯一项目/工作区容器入口，项目打开、切换、新建与 GitHub 导入由 ProjectTabBar、已有项目 Tab、`new-project-tab` 与项目启动器承担。ProjectSwitcher（compact）、Top Tabs 和新建 Tab 必须复用同一项目启动器，并显示已有项目、创建自定义项目、从 GitHub 导入三个入口。
- `UI-WS-005`：项目启动器必须明确 GitHub 是当前唯一外部导入源。GitHub 授权、稳定 binding 或回填未接通时只能显示 pending/unauthorized/error，不得创建伪造项目、伪造 binding 或显示成功。
- `UI-WS-006`：关闭 Tab 只关闭 UI 会话，不得删除项目；关闭 Tab 或确认项目已删除时必须清理对应的 Work List restoration。应用重启后必须恢复已持久化的有效 Tab 和 active Tab；项目已删除或无权访问时保留 Tab 并显示不可访问、重试和关闭入口。
- `UI-WS-007`：创建自定义项目必须调用服务端 typed command，并在成功后由当前 Tab 或新 Tab 打开；当前 Tab 存在未保存草稿时不得静默替换项目。
- `UI-WS-008`：项目 Tab 必须用文字、图标或无障碍值表达 launcher、loading、ready、unavailable、failed 与 restricted 状态，不得只用颜色区分；`.windowTitle` Tab 始终单行，compact / standalone 回退不得把与项目名相同的状态标题重复显示为第二行。
- `UI-WS-009`：Regular macOS 窗口必须使用全高导航侧边栏；launcher、idle/loading、ready、restricted、unavailable 与 failed 等所有项目 Tab 状态必须保持在同一个全高工作区壳层内，不得回退 standalone TabBar、卸载 Sidebar 或插入顶部空白带。Sidebar 顶部只显示一个 Workspace Switcher；launcher 状态下 Sidebar 不承载项目搜索、项目列表或新建/GitHub 导入入口，仅保留工作区导航、个人设置或简短非项目状态提示；项目打开、切换、新建与导入由右侧 workspace titlebar 的 ProjectTabBar（已有项目 Tab + `new-project-tab`）与项目启动器承载；titlebar 不得再渲染 `project-switcher`。非 launcher 的无活动模型状态显示明确的加载/受限/不可用状态空态，不得伪造项目导航或 Snapshot。窗口 traffic lights 与唯一 sidebar toggle 必须位于侧边栏顶部同一水平基准线；展开态 sidebar toggle 必须贴齐侧边栏右侧，并与内容区 8pt inset 对齐；折叠态恢复按钮保留在 workspace titlebar 左侧；侧边栏从窗口顶边贯穿到底边，项目 Tabs 只能从右侧工作区边界开始。顶部只显示一个 WorkspaceSwitcher，禁止在其下堆叠 ProjectSwitcher；当前项目入口由右侧 workspace titlebar 的 ProjectTabBar 表达，中部只显示固定导航与当前团队，不得渲染“收藏”分组或收藏快捷项（项目审计、交付链路样例、计划深度等继续通过现有 toolbar / More 菜单 / 项目上下文入口保持可达，不得重新进入 Sidebar 收藏区）；personal profile row 固定底部。当前快照是项目级状态，必须放在右侧 workspace titlebar 的 trailing edge，以紧凑 `workspace-snapshot-status` 入口显示 Revision 与今日完成，并通过 popover 展示完整进度；禁止把快照卡片放入 Sidebar 导航内容。Snapshot 入口不得覆盖项目 Tabs、新建 Tab 或窗口控制；宽度不足时必须收为 icon-only，同时保留完整 accessibility label/value。同一层级导航条目必须共用图标列、标签起点、左内边距和水平中心线。选中态必须是全圆角、无描边、半透明浅灰胶囊，并使用强调色图标和标签；未选中态不得绘制背景胶囊。折叠后必须保留唯一 toggle，并让右侧工作区扩展到窗口右边界。个人 Workspace 的 Sidebar 必须按 `UI-WS-022` 保持「工作视图 / 个人设置」；无论当前 Tab 是 ready、restricted、unavailable 还是 launcher，都不得用空态替换个人空间的固定 Sidebar 与个人设置入口。

- `UI-WS-010`：Regular macOS Full-Height Sidebar 与 iOS/iPadOS regular Sidebar 不得渲染 ProjectSwitcher，也不得把项目名称、色点或 chevron 作为第二行堆叠在 Workspace Switcher 下方。当前项目必须由右侧 workspace titlebar 的原生 ProjectTabBar（含当前项目 Tab 与新建 Tab `+`）表达；项目 code、Repository、binding/freshness 与授权状态继续通过项目 Tab、项目启动器和 help/AX value 提供，不得长期占据 Sidebar 顶部。iOS compact 项目标题继续保留 ProjectSwitcher；iOS/iPadOS regular Sidebar 与 macOS Full-Height Sidebar 一致，只显示 Workspace Switcher。

### 4.2.1 看板任务卡

- `UI-CARD-001`：看板任务卡必须采用内容驱动的两层结构：主行承载完成控件与标题，元数据行仅在存在有效元数据时出现并紧随标题下方；不得使用固定三行或固定最小高度把操作分散到四角。
- `UI-CARD-002`：主行完成控件必须与标题首行文字视觉中心精确对齐，不得因估算行高落到标题与元数据行之间；多行标题只对齐首行。标题是卡片的最高对比度主体。状态分列看板的状态只由列头表达，卡片内不得再显示 `进行中` / `受阻` 等重复状态徽标；`.todo` 与 `.done` 的完成语义只能由主完成控件表达，元数据行不得再显示同心圆圈或第二个对勾。
- `UI-CARD-003`：人员分组看板中，列头已表达负责人时，卡片不得重复显示与当前列负责人相同的头像；仅当任务存在其他共享负责人时，以单色 `person.2` 符号和去重后的次级文字提示其余负责人。未分配列不得显示占位头像。
- `UI-CARD-004`：元数据行必须从标题文字起始线左对齐；优先级徽标必须固定为单行 `P0/P1/P2/P3` 胶囊，不得把 `P2` 拆成两行；计划日期、负责人和备注不得截断成 `D…` / `M…` 等单字母。空间足够时元数据排列在一行；空间不足时使用 `ViewThatFits` 回退为两行（优先级 + 计划日期一行，负责人 + 备注一行），不得让任何短标签竖排、缩窄字符或压缩标题。备注入口必须紧跟负责人或元数据簇，不得被无限伸展的占位推到卡片右边缘，并保留 help 与 AX 标签。无元数据时不占行；正常优先级使用中性单色，只有 `urgent`、`blocked` 与完成态保留克制的系统语义色。
- `UI-CARD-005`：卡片内交互图标必须使用统一 SF Symbols 光学重量与单色渲染，不得同时混用高饱和填充头像、彩色实心旗帜和小号状态圆圈。iOS 触控热区不得小于 `44×44pt`；macOS 标准字号的完成、备注与更多操作热区为 `32×32pt`，macOS Accessibility 字号仍保持 `44×44pt`。macOS 标准字号必须使用 `32×32pt` 动作热区释放标题横向空间，视觉符号应小于热区并保持居中。
- `UI-CARD-006`：看板交互卡片必须使用单一平铺系统色调表面（`Color.primary` 的低透明度明度阶梯或系统背景），不得使用 `Glass.regular` 玻璃胶囊、亮灰描边、内高光或重投影；暗色模式只通过克制的明度阶梯与内容层级区分卡片和列背景。仅选中态或 Increase Contrast 允许轮廓；Reduce Transparency 必须回退到不透明系统背景。
- `UI-CARD-007`：macOS 的 `...` 更多操作仅在指针 hover 或键盘 focus 时显现并淡入，离开后淡出；`contextMenu` 始终提供编辑、查看历史和详情、完成切换与删除。iOS 保持可见的 `任务操作` 入口，且不得依赖 hover 才能操作。
- `UI-CARD-008`：卡片必须保留 `toggle-task-*`、`task-notes-*` 与 `任务操作` 稳定无障碍标识；卡片默认无障碍动作必须打开任务详情，完成与备注保持独立子控件，不得把完成切换扩展成整卡唯一动作；VoiceOver 必须读出标题、状态、优先级、负责人和是否有备注。深色模式、Reduce Transparency、Increase Contrast、Reduce Motion 与 Accessibility Dynamic Type 下不得出现重叠、裁切或不可读文字。

### 4.3 R3 计划深度 UI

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

### 4.4 Work List UI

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
- `UI-WORK-015`：Work List 的 regular-width 桌面工具栏必须只有一行，并以单层原生展示形态 Menu 胶囊占据 leading title 位置；不得再显示重复的工作区标题或说明副标题。该行依次承载展示形态、搜索、事项范围、筛选、一个原生「更多」菜单和唯一 primary `新建`，且 `新建` 固定在 trailing edge。刷新、交付链路、项目审计、保存视图、排序、分组、列配置和展开折叠等低频动作进入「更多」菜单，不得与高频筛选和 primary action 同权并列。结果总量、完成率和状态计数使用底部 Finder 式状态栏，不得在工具栏重复显示结果数、同步时间或 Revision 调试字段。Regular macOS 在 1142pt 窗口、标准字号下必须保持单行；单行搜索框最大宽度为 360pt，并在其右侧保留明确间距后再排列事项范围、筛选+更多和唯一 primary 新建。只有在 `horizontalSizeClass == .compact`、Accessibility Dynamic Type 或工作区内容宽度小于 860pt 时才允许换成最多两行；两行时同样必须保持单一「更多」入口。不得在窗口 toolbar 或其他标题区重复同一动作或标题；accessibility identifier 必须全局唯一。交互 Demo 只定义信息层级和空间结构，落地必须使用 macOS SwiftUI 原生控件、材质、焦点/hover/selection 与可访问效果；不得照搬 Web 的卡片、按钮或阴影外观。独立 Peek 内的交付链路在宽屏必须采用左主右辅双栏：左侧宽主列展示当前聚焦节点详情，右侧窄辅助列展示总体状态与阶段/节点流程链路；窄屏回退单栏时先呈现当前节点详情，再呈现整体流程链路。

### 4.5 待办、日历与笔记三入口

- `UI-DOC-001`：macOS Full-Height Sidebar 与 iOS / compact 主导航的一级固定入口只能是「待办」「日历」「笔记」，顺序固定；Workspace Switcher 仍按 `UI-WS-012` 位于最上层。人员排期、看板、计划深度、项目审计、交付链路等高级视图必须收纳到单一「更多」或项目上下文菜单，保持可达但不与三条日常主线同权。
- `UI-DOC-002`：没有有效保存的全局视图选择时，客户端必须默认进入「待办」；日历进入时沿用 `UI-CAL-005` 默认周视图，笔记进入时默认显示当前 Workspace / Project 的 Markdown 文件列表和正文预览。切换 Workspace 或 Project 时不得串用上一上下文的文件、筛选或草稿。
- `UI-DOC-003`：「待办」只消费权威 Task 文档并按可读清单呈现标题、完成态、截止 / 计划日期、时间块、优先级与负责人；完成切换、编辑和排序必须经 typed command。Note 文档只有在显式转换为 Task 后才进入待办，不得与任务混成未声明事实。
- `UI-DOC-004`：「日历」复用日 / 三日 / 周 / 月 / 列表与时间块合同，只显示当前搜索 / 筛选范围内带自然日期或时间块的 Task 文档；从日历创建或移动文件后，待办、笔记文件列表与本地镜像必须消费同一 revision 投影。
- `UI-DOC-005`：「笔记」以文件列表 + Markdown 预览 / 编辑器呈现当前上下文中可访问的 Task 与 Note 文档；编辑 Task 正文与从任务编辑器编辑 `notes` 是同一权威字段，显示冲突、无权限和保存状态，不得建立独立笔记副本。
- `UI-DOC-006`：文件式编辑必须显示标题、类型（任务 / 笔记）、相对路径或文件夹面包屑与所属 Workspace；重命名、移动、转换、复制为导出文件和删除通过原生菜单提供，删除必须确认，失败不清空本地草稿，并为关键动作提供唯一 AX identifier。
- `UI-DOC-007`：全局或上下文快速捕获必须可键盘到达且默认创建 Note 文档；当用户选择日期、状态或时间块时创建 Task 文档；两者必须经同一文档合同提交并在成功后进入待办 / 日历 / 笔记对应投影，禁止先本地插入伪文件再后台补偿。
- `UI-DOC-008`：个人与团队 Workspace 复用 `UI-WS-012` 至 `UI-WS-016`：个人 Workspace 始终置顶且不提供共享入口，团队 Workspace 显示当前角色；三入口的列表、搜索、最近打开和本地镜像只显示当前 Workspace / Project 授权范围，Workspace 切换时立即隐藏旧范围。
- `UI-DOC-009`：文件编辑器与 Markdown 工具区遵循 Apple HIG 和 `UI-GLS` / `QA-UI-018` / `QA-UI-019`：使用系统分组与原生控件、单一编辑视口，不叠加彩底毛玻璃或大圆角悬浮卡片；正文优先、元数据克制，macOS pointer target 至少 32pt、iOS 触控目标至少 44pt，支持 Light / Dark / Accessibility 3、键盘与 VoiceOver。
- `UI-DOC-010`：高级视图收纳后必须保持既有能力可达：人员排期、Work List、看板、项目审计、计划深度与交付链路不得被删除或改变权限；顶层表格视图模式不属于保留范围，必须按 `UI-PPL-001` 与 `UI-PPL-054` 移除；首次从「更多」进入时保留当前 Project Tab 上下文，并提供返回待办 / 日历 / 笔记的清晰路径。

## 4.6 本地优先游客、登录与同步体验

- `UI-LFS-001`：首次启动、缺少 endpoint/CA/token 或断网时，应用必须直接进入本地游客个人空间，展示待办、日历与笔记可用内容；不得显示登录墙、配置错误页或阻塞式网络加载。账户入口以次级状态显示“游客 · 仅在此设备”，不制造数据丢失恐惧。
- `UI-LFS-002`：登录、同步、设备与会话入口必须始终可从个人账户 footer 和原生 Settings 的「工作 / 个人空间」分组到达。未登录时显示登录入口；已登录时显示账号、同步开关、真实状态、最后成功同步时间和设备管理入口。设置界面遵循 `UI-SET-001` 的系统 `Form(.grouped)`、原生 `Toggle` / 列表行 / 分隔线，禁止自定义玻璃卡片、渐变背景和夸张权限徽章。
- `UI-LFS-003`：首次开启云同步必须显示独立确认 sheet，明确列出将同步的数据类别（个人 Task / Note 文档、Project / 目录、个人偏好）、当前设备名、云端加密与传输保护摘要、可随时关闭同步和登出策略；确认按钮必须具体（如“开启同步”），不得预选、暗黑模式诱导或一键上传。用户取消后保持 `local_only`。
- `UI-LFS-004`：同步状态必须直接映射合同状态：`local_only` / `disabled` / `offline` / `pending` / `syncing` / `up_to_date` / `conflict` / `auth_required` / `revoked` / `error`。状态文本使用系统 secondary label 与语义图标，不只依赖颜色；`pending`、`conflict`、`revoked`、`error` 与尚未同步不得显示为“已同步”，最后同步时间必须来自真实成功事实。
- `UI-LFS-005`：游客和个人空间离线编辑必须即时保存并在本地界面显示成功；网络失败只呈现克制的待同步状态和可重试入口，不得阻塞编辑器、回滚本地内容或弹出面向开发者的网络错误。团队 Workspace 的在线只读/禁用写入规则保持不变。
- `UI-LFS-006`：发生同步冲突时，入口必须显示可解释的 conflict 状态与受影响文档数量，并允许在原生 popover / sheet 中查看本地与远端差异；至少提供“保留本地”“采用远端”“保留两者”“手工合并”。Markdown 正文冲突必须保留双方完整内容，禁止默认覆盖；解决后状态回到真实 pending / up_to_date。
- `UI-LFS-007`：关闭同步、登出和撤销设备必须分别提供不同确认文案与后果说明。登出默认保留本机游客数据；存在未同步账号内容时必须让用户选择先同步、另存为游客副本或明确确认保留本机加密副本。撤销设备必须说明“旧设备已下载的数据不会被远程擦除”，且不得与普通登出混淆。
- `UI-LFS-008`：设备管理列表必须使用原生列表行显示设备名、平台、当前设备标记、最后活动和状态；撤销为破坏性操作，要求二次确认并显示结果。当前设备撤销必须给出额外警告并允许用户取消。所有动作提供稳定 AX identifier（如 `sync-device-row-<id>`、`sync-device-revoke-<id>`）。
- `UI-LFS-009`：Kshift 的交互式账号登录只显示原生 Sign in with Apple（macOS/iOS 使用 AuthenticationServices），不显示密码、邮箱密码或第二 provider；必须在系统授权前显示清晰意图、授权取消/失败/配置缺失/网络不可用状态。登录成功后不得在 UI、日志、崩溃报告或剪贴板回显 Apple identity token、authorization code、nonce、access/refresh token、密钥或原始认证错误；macOS pointer target 至少 32pt，iOS 触控目标至少 44pt，完整支持 VoiceOver、键盘、Light / Dark / Accessibility 3 与 Reduce Motion。
- `UI-LFS-010`：本地密钥不可用、store 损坏、schema 过新或解密失败时必须 fail closed：保留原文件，显示可理解的原因与“导出诊断 / 恢复 / 退出”安全动作，禁止显示空清单伪装成功或自动创建新 store 覆盖旧数据。
- `UI-LFS-011`：登录、同步开关、设备管理和冲突面板必须在 macOS、iOS 与 Windows Preview 保持相同信息架构、状态语义和操作结果；macOS/iOS 显示原生 Sign in with Apple，Windows Preview 首批只可显示已登录状态/同步/设备管理，不得展示无功能的假 Apple 登录按钮；Apple web 登录另立决策。Windows 使用高对比内容底板与原生 gpui 控件，禁止复制 Liquid Glass 或在 UI 层实现加密、同步或冲突算法。
- `UI-LFS-013`：账户身份关联必须在原生 Settings/账户表面显示当前是否已关联 Apple、Private Relay 语义、已登录账号和可恢复冲突；关联动作必须通过显式授权并调用服务端，不得按邮箱自动合并或显示假的已关联状态。取消授权、Apple 配置缺失、subject 已被其他账号绑定与网络失败均保留原状态并显示可恢复错误。
- `UI-LFS-012`：Workspace / 账号切换、登出、设备撤销、同步关闭和登录失败回退时必须立即清除旧上下文的内存投影、搜索、选择、Popover 和 draft；游客本地个人空间与云端个人空间分开展示，禁止短暂串显其他账号、其他 Workspace 或其他成员的标题、标签或排期。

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
- `UI-GLS-003`：看板交互卡片遵循 `UI-CARD-006` 使用平铺系统色调表面，不使用 Liquid Glass。人员排期任务条使用 SwiftUI 原生 `.glassEffect(.regular.tint(...).interactive(), in: Capsule(style: .continuous))`。禁止把 `.buttonStyle(.glass)` 用作最终任务条。禁止自绘玻璃效果。文字和控件必须保持稳定对比度。
- `UI-GLS-004`：纯展示和密集内容默认使用标准材质。玻璃可以只作为外层容器。
- `UI-GLS-005`：同屏玻璃 effect 和 container 必须有性能上限。
- `UI-GLS-006`：超过实测预算时，优先保留导航和当前操作卡片。
- `UI-GLS-007`：使用系统语义色和 tint。禁止用玻璃透明度承载状态含义。
- `UI-GLS-008`：Window primaryAction toolbar 必须使用 one-level hierarchy。Secondary actions 使用 neutral `KshiftCompactGlassButtonStyle`。At most one primary action 使用 `KshiftCompactAccentGlassButtonStyle`。Visual height 必须为 34pt。Outer hit target 不得小于 44pt。Accent glass opacity 不得高于 `0.18` in Light Mode and `0.30` in Dark Mode。禁止 multiple `.glassProminent` actions。
- `UI-GLS-009`：Toolbar controls 必须按语义而不是只按位置分组。`Navigation / Period`、`View / Display`、`Utility` 和 `Primary` 是可复用的四个操作簇；同一簇内相邻 secondary controls 必须共用一个 `GlassEffectContainer` 并形成连续胶囊。不同簇之间必须有至少 8pt 的视觉间距；系统 toolbar 必须使用 `ToolbarSpacer` 或等价原生分隔，禁止用负 spacing、自绘背景或伪分隔线制造组边界。
- `UI-GLS-010`：每个导航场景最多有一个 primary action。`新建` 必须位于 trailing edge、使用独立容器和 accent glass，不得与刷新、筛选、排序、审计或 workflow action 合并。Conditional utility action 必须留在 secondary utility cluster；出现或隐藏时不得改变 primary action 的位置和语义。
- `UI-GLS-011`：Conditional toolbar controls 必须使用稳定的 `glassEffectID` 和原生 container transition。开启 Reduce Motion 时必须关闭 morph 动画；不得通过重建整个 toolbar 或替换 selected control 来触发动画。
- `UI-GLS-012`：iPad regular 与 iPhone compact 的系统 toolbar 必须使用多个 `ToolbarItemGroup` 表达语义组，并在组之间使用 `ToolbarSpacer`。禁止把 view picker、filter、refresh、audit 和 primary create 全部塞入同一个 `ToolbarItemGroup`。Compact overflow 只能吸收低频 secondary actions，`新建` 保持独立且可单手到达。
- `UI-GLS-013`：People Schedule、Work List、Board、Calendar 和 Table 必须复用同一 toolbar group primitives 与 `Navigation / Period → View / Display → Utility → Primary` 顺序。允许因可用宽度折叠控件，但不得改变组的语义或让某一组跨场景变成不同含义。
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
- `QA-UI-019`：Task editor HIG form audit 必须通过结构测试和真实 App 验证：Task editor sheet 与 anchored new-task/quick-edit popover 内容区均不得含渐变、glass card、`ultraThinMaterial` 或 `GlassEffectContainer` 表单底板；必须共用系统原生 `Form(.grouped)` 与固定列宽 label/control 表单；主标签列固定宽度且左对齐，所有行的首列标签共用同一左缘、控件共用同一控件左缘，次列标签左对齐并紧跟其控件，禁止尾部对齐造成标签左缘参差；标题为首行无边框输入，描述紧随其后；regular sheet 与 regular popover 上优先级、状态各自独立一行且状态位于优先级下方；regular width（非 compact、非 Accessibility 大字号）下简约与详情均将全天、开始、结束合并为同一水平行，且行内不显示“开始”“结束”文字标签；非全天时在开始与结束之间显示只读紧凑时长标识（如 `30m` / `1h` / `1h30m`），全天时用克制的方向分隔符连接起止日期；compact 或 Accessibility 大字号回退时全天、开始、结束各自一行；regular popover `简约` 使用 `420pt × 680pt`、`详情` 使用 `720pt × 720pt`；compact anchored popover 使用 `320pt × 520pt`；regular sheet `简约` 使用 `680pt × 720pt`、`详情` 使用 `900pt × 760pt`，事件表单原生控件必须完整容纳且不得裁切、截断或缩小；compact 或 Accessibility 大字号回退垂直 label/control 行；优先级与状态必须均为紧凑同口径平铺分段选择器，不得使用下拉菜单：优先级为 P0/P1/P2/P3 彩色语义分段（P0 红、P1 橙、P2 蓝、P3 中性灰），状态为待处理/进行中/受阻/已完成语义色分段（待处理灰、进行中蓝、受阻橙、已完成绿）；两者逐项以文字和语义色区分且不能只靠颜色，使用中性轨道与当前值语义色的浅底/描边，选中态必须对应当前值语义色且不得统一显示蓝色，并通过 `accessibilityRepresentation` 保留原生 segmented Picker 的 AX 组/单选语义；负责人为原生 menu；全天必须使用原生 checkbox（macOS）或系统 toggle（iOS）；非全天时开始与结束的日期按钮必须打开原生 graphical `DatePicker` 日历 Popover，时间按钮必须使用原生 `Menu` 下拉列表并保留唯一 AX identifier、当前值、15 分钟时间选项与相对时长结束选项（打开时当前值优先置顶并勾选、保留已有任意分钟值），结束菜单行只显示目标 `HH:mm` 时间且不追加重复时长文案，全天时只显示日期控件；不得出现日期段落/小时段落行、`不指定 / 时间块` segmented、可编辑 `工时 / 小时 / 天` 单位组或独立时长 `Stepper`/范围摘要，关闭全天后恢复预设时间段，开启全天发送 clear patch，且不得改变既有优先级/状态分段数量、grouped Form 的 `.labeledContentStyle` 对齐与全天/开始/结束对齐；popover 与 sheet 必须完整呈现原生标签菜单行和其 checkmark 多选 popover + 新建输入；不得把常驻自定义彩色胶囊作为标签行；Popover 与 Sheet 表单的标签区域后不得出现 `最近历史` Section 或 `task-detail-history-summary`，完整历史只通过 regular Sheet footer 的显式 `历史` 按钮 / Task History popover 访问；简约模式必须显示紧凑 Markdown formatting toolbar 并以紧凑多行描述输入呈现，可隐藏实时预览 header 以节省垂直空间；regular 简约描述输入视口至少为 `120pt`（Popover）/ `144pt`（Sheet），不得回到过矮输入区；详情模式必须显示至少 `280pt`（regular popover）/ `448pt`（regular sheet）/ `240pt`（compact）Markdown 大编辑视口且保留标题与全部元数据行，且不得显示“编辑基于任务版本”等内部元数据行；控件高度、行对齐和字段可读性一致；负责人菜单的可见内容（头像）必须与优先级/状态分段选择器、日期/时间下拉控件共用同一可见控件左轴；覆盖 Light、Dark、Accessibility 3、AX audit 和 save/reopen round-trip。
- `QA-UI-020`：Markdown TODO 与有序 TODO 必须通过 formatting-engine / parser / toolbar composition / Live Preview styler / read-only renderer 单元测试和真实 App Before/After 验证：工具栏包含 `待办事项` 与 `有序待办` 按钮及稳定 AX identifier；空行、单行、多行选区的插入、编号递增、重复切换与列表类型转换均正确；Light、Dark、Accessibility 3 下 checkbox 与标记无裁切，AX audit 0 issues；macOS / iOS Debug build、R0、catalog、platform/UI boundaries、CLI contract 与 reverse coverage 实际通过，未运行项必须写明原因。
- `QA-UI-021`：交付链路详情 Apple HIG 审计必须通过结构测试和真实/渲染 fixture 验证：core List/Section 使用系统背景与原生行，不出现嵌套材质卡片、硬边框、圆角内容底板、胶囊状态装饰或横向阶段/节点卡片轨道；宽屏必须验证左主右辅布局顺序、左侧宽度大于右侧、右侧承载总体状态与阶段/节点流程、左侧只承载当前聚焦节点详情且选择右侧节点后详情同步更新；narrow 760×1260 与 WorkItemPeek 540×760 单栏必须先展示当前节点详情再展示整体流程。Light/Dark、Accessibility 3、regular 1180×1420、narrow 760×1260 与 WorkItemPeek 540×760 均无裁切或溢出；阶段/节点/规则筛选、DisclosureGroup、只读/截断/权限/加载/刷新失败状态和全部既有 AX identifier/label 保持可达。必须运行 DeliveryPipeline、WorkItemProjection、R0、macOS build；真实 AX/VoiceOver/性能未运行时逐项记录原因。
- `QA-UI-023`：macOS 看板卡片与暗色顶部区域迭代必须通过结构测试、真实 App Before/After 与 AX 审计：看板列宽下限不低于 `280pt`，水平边距 `20pt`、列间距 `10pt`，1142pt 窗口使用 viewAligned 横向滚动且列头计数不被裁切；完成控件必须与标题首行精确对齐，备注入口必须紧邻负责人元数据；状态分列卡片内无重复状态徽标，优先级单行、负责人/计划日期不截断成单字母，元数据空间不足时两行回退；已完成卡片无删除线；暗色卡片与列底色保持克制明度阶差，无玻璃胶囊/亮描边/重投影；暗色项目 Tab、新建项目 Tab、Snapshot、日期组、搜索框、筛选、overflow 和唯一 `+ 新建任务` 均为平铺原生控件且 AX 标识唯一；1142pt、940pt 与 Accessibility 3 下无裁切。必须运行 BoardTaskCardPresentationTests、PlannerBoardCalendarLayoutTests、ToolbarCompositionTests、WorkspaceSnapshotToolbarTests、完整 Swift tests、macOS/iOS Debug build、R0、spec governance、platform/UI boundary 和真实 App Board 截图。

- `QA-UI-025`：Workspace Option A 必须通过领域/合同/服务端/数据库/SwiftUI/Windows 的跨层验收：默认个人 Workspace 始终置顶且首次进入默认；已有安装迁移后所有项目/成员/GitHub binding 完整进入迁移 Workspace；多 Workspace 切换只显示目标分区项目、Tab、搜索与筛选，跨 Workspace 读写由服务端拒绝；Owner/Admin/Member/Guest 权限矩阵和最后 Owner/成员移除保护通过；Workspace 命名/颜色、成员添加/变更/移除、个人 Workspace 限制与新团队 Workspace 创建可操作；旧客户端省略 `workspace_id` 兼容与新客户端严格过滤均验证。必须运行 migration integration、server/core/client/ffi tests、完整 Swift tests、macOS/iOS/Windows build、capability/platform/UI/reverse/CLI/R0/spec governance，以及真实 App Light/Dark/Accessibility 3 与 AX 审计；未运行的 Windows/设备运行项必须显式记录原因。
- `QA-UI-026`：共享日历多视图必须通过 `PlannerBoardCalendarLayoutTests`、结构测试、真实 macOS App 与 iOS Debug build 验证：单一 `日历` 入口可切换 `日 / 三日 / 周 / 月 / 列表`；范围、导航步长、首日偏好、项目时区和跨日投影正确；presentation 按 Workspace/Project/Tab 会话恢复；列表按日期分组并覆盖空态；五视图在 Light、Dark、Accessibility 3、1142pt 与窄屏下无裁切、无重复 AX identifier；工具栏和内容区不得保留旧月历重复导航。
- `QA-UI-027`：Task 时间块日历落地必须通过 domain/contract/FFI/AppModel 测试、`CalendarTimeBlockTests`、`PlannerBoardCalendarLayoutTests`、`ToolbarCompositionTests`、macOS/iOS Debug build、真实 App Before/After 与五视图 AX audit：覆盖创建、移动、resize、清除、跨午夜、重叠 lane、全天带、月历溢出、列表时间范围、冲突/权限失败、15 分钟吸附、编辑器 round-trip、Light/Dark/Accessibility 3、1142pt/窄屏和唯一 AX identifier；任何拖拽/缩放/清除不得使用本地伪状态或假成功。
- `QA-UI-029`：Apple Calendar 式日视图必须通过结构测试、时间块测试、`ToolbarCompositionTests`、macOS/iOS Debug build、真实 App Before/After（人员排期 `.day` 与日历 `.day`）、Light / Dark / Accessibility 3、regular / 窄屏与 AX audit：验证时辰表、全天带、当前时间线、迷你月历、选中事项详情预览、点击选择 / 双击打开、紧凑详情回退与唯一 AX identifier；同时验证 `.week` / `.multiDay` / `.month` / `.year` / `.agenda` 不回归，且所有写入继续消费权威快照。
- `QA-UI-030`：新事件视图预设与 Apple Calendar 事件表单必须通过结构测试、`CalendarTimeBlockTests`、`ToolbarCompositionTests`、macOS / iOS Debug build、真实 App Before/After（日 / 周、Light / Dark / Accessibility 3）和 AX audit：验证日 / 三日默认非全天且 60 分钟、周 / 月 / 列表默认全天、空白小时格 / 全天带单击不得创建任务、双击按上下文预设并立即显示草稿任务卡片、新任务 TaskEditor Popover 必须锚定到草稿任务卡片 rect bounds、取消 / Escape / 外部关闭清理草稿卡片且保存后草稿卡片由权威任务卡片替换、已有时间块 / 全天任务单击打开事件锚定 quick-edit Popover 而非 Sheet、日视图右栏使用紧凑 5/6 周月历并显示只读表单预览、Markdown 预览点击触发 anchored 编辑 Popover、日视图右栏编辑按钮打开 Popover、时间块键盘聚焦态无蓝色系统 focus ring 且通过优先级语义色填充强调而非外描边，常态 / 悬停 / 选中聚焦的填充层级明确可辨；状态仅由语义图标与文本表达、Tab / Return / Space 仍可定位与激活、全天 checkbox、日期按钮打开 graphical 日历 Popover、开始/结束时间下拉 Menu（15 分钟步进、当前值优先置顶、结束菜单显示 `目标时间 · 紧凑时长` 且勾选当前值、紧凑时长与排期行统一为 `30m` / `1h` / `1h30m`，VoiceOver 仍读完整中文时长）、取消/勾选全天、既有日期范围 + 时间块任务 save/reopen 无损、跨午夜和 compact / Accessibility 回退；不得出现日期段落/小时段落行、裁切、重叠或重复 AX identifier。
- `QA-UI-031`：Settings 与自动更新状态流必须通过结构测试、`KshiftUpdateTests`、`KshiftAdapterBoundaryTests`、`make swift-test`、macOS / iOS Debug build、真实 App fixture 走查、Light / Dark / Accessibility 3 与 regular / 窄屏截图和 AX audit：验证 native `NavigationSplitView` sidebar + `Form(.grouped)` detail、compact `NavigationStack` 回退、四个分类切换、无自定义卡片/玻璃/粗描边、排期控件与 about 信息；并验证启动/前台节流自动检查、开关关闭后自动请求与待执行安装停止、自动更新开启时 found → 进度下载 → ready 不经过手动 available、后台下载进度/重试续传/SHA-256 与签名验证、ready 的“退出或 60 秒无窗口后自动安装”与“立即重启安装”、自然退出 helper 替换/失败回滚、最后窗口关闭后 60 秒自动安装且重开窗口取消、异常退出后从持久化载荷恢复 ready 且不重复下载、Debug/DerivedData 安全回退、失败重试、不兼容原因、release notes 与 iOS handoff；所有状态和分类在主文案/AX 中可区分，无裁切、重叠、重复 AX identifier，且更新操作不改变项目/任务/Workspace 数据。
- `QA-UI-028`：文件化待办、日历与笔记工作空间必须通过文档合同 / 迁移 / 真实文件系统 / SwiftUI 结构测试、macOS 与 iOS Debug build、真实 Server App Before/After 截图与 AX audit：验证一级导航只有待办 / 日历 / 笔记且高级视图次级可达；创建 Task / Note 文件、重命名 / 移动 / 转换、Markdown 正文与 frontmatter 往返、个人 / 团队 Workspace 隔离、本地镜像冲突 / 权限失败、Light / Dark / Accessibility 3、1142pt / 窄屏与唯一 AX identifier；不得以 Demo 本地状态或未经 typed command 的镜像写入替代真实权威结果。

- `QA-UI-011`：Liquid Glass toolbar 必须通过 semantic-group composition tests、macOS 与 iOS Debug build、真实 App Before/After 截图、AX audit 和 compact touch-target 检查；必须验证同一语义簇只有一个连续 container、不同组有明确 spacer、每个导航场景最多一个 primary action。
- `QA-UI-012`：PeopleSchedule density metrics 必须有单元测试和真实 App Before/After。macOS compact density 必须验证 `26pt` visual height、`32pt` pointer hit target、`32pt` lane pitch 和 `36pt` single-lane row；iOS 必须继续验证 `36pt` visual height 与 `44pt` touch target。负荷矩阵必须另行验证 macOS compact `48pt` 基础行高、每格最多 2 条任务摘要与原生 `+N` overflow Menu、相对旧固定 `84pt` 行高的可见人员行容量提升至少 25%，表头在少量人员、高视口与窗口缩放时始终贴齐工具区下缘且顶部无空白，以及 Light、Dark、Accessibility 3 下无裁切。
- `QA-UI-013`：Regular macOS workspace snapshot 与 People Schedule adaptive toolbar 必须通过结构测试、真实 App Before/After、Snapshot popover 交互、AX audit 和 1142pt 窄窗口截图。必须验证 Sidebar 不再包含快照卡片、Snapshot 入口全局唯一、窄窗口使用双行分组且右侧 utility controls 无裁切。
- `QA-UI-014`：Toolbar surface 测试必须验证 macOS 多选项工具栏使用单层 Menu 胶囊，Menu 外没有第二层玻璃或 segmented 轨道；iOS 继续验证原生 segmented `Picker` 位于 plain group；纯裸按钮组仍形成连续 glass cluster。Work List layout/scope、People Schedule presentation/period/density 和 compact Planner view picker 必须覆盖 Light、Dark、Accessibility 与 1142pt 截图（平台适用时）。

- `QA-UI-015`：Regular macOS Full-Height Sidebar 必须通过结构测试、真实 App Before/After、Light/Dark/Accessibility 3、1142pt 窗口和 AX audit，验证 Sidebar 顶部只有一个 44pt Workspace Switcher（`workspace-switcher` 唯一），其可见内容仅为色点 + 名称 + chevron，不包含“个人 · 所有者”等类型/角色描述，菜单项只显示名称与 checkmark 且 AX 保留 kind/role；Sidebar 内不得嵌套 `project-switcher` 或同形项目列表；右侧 titlebar 必须保持 `project-tabs`、当前项目 Tab 与 `new-project-tab` 可达，且不得出现 `project-switcher`；Workspace 切换、项目启动器打开/切换与项目 Tab 切换不得回归。iOS compact 既有 ProjectSwitcher 入口保持不变；iOS/iPadOS regular Sidebar 不显示 ProjectSwitcher。
- `QA-UI-024`：Regular macOS 新项目 Tab 与 Apple 原生项目浏览器必须通过结构测试、真实 App Before/After（Light、Dark、Accessibility 3、1142pt 与窄屏）、AX audit、完整 Swift tests、macOS/iOS Debug build、R0、spec governance、platform/UI boundary、catalog 与 reverse coverage：验证所有项目 Tab 状态持续使用全高工作区壳层，Sidebar 顶部仅一个 Workspace Switcher 且不承载项目搜索、项目列表、项目行、新建与导入入口，launcher 与 ready 状态右侧 titlebar 均暴露 `project-tabs` 与 `new-project-tab`，且不得出现 `project-switcher`；点击 `new-project-tab` 后打开 `project-launcher` 紧凑单列项目启动器，验证项目打开/切换、在新 Tab 打开、Create grouped Form、GitHub 导入回退、受限项目、空工作区与搜索无结果，以及主内容区不出现第二列项目列表或三栏拓扑；验证侧边栏折叠/恢复、项目 Tab 单行无重复副标题，以及 Light/Dark/Accessibility 3 与 1142pt/窄屏无裁切和唯一 AX identifier。

- `QA-UI-016`：Regular macOS Work List 必须在 1142pt 窗口、标准字号下通过真实 App 截图和结构测试验证单行工具栏；搜索框不超过 360pt，`新建` 位于 trailing edge。还必须验证 Accessibility 3 与内容宽度小于 860pt 时回退两行、控件无 overlap/clipping、全部既有 AX identifier 可达。

- `QA-UI-017`：Regular macOS Full-Height Sidebar 展开态必须通过结构测试、真实 App Before/After、Light/Dark/Accessibility 3 与 AX audit 验证 sidebar toggle 位于右侧 8pt inset；同时验证折叠态恢复入口、44pt hit target、help、快捷键和唯一 `mac-sidebar-toggle` identifier。

## 7.1 人员排期工作区

- `UI-PPL-001`：`PlannerViewMode` 必须且只能包含人员排期、工作列表、看板、日历四种顶层模式，不得包含顶层表格模式；视图切换器和侧栏必须按该顺序排列，并把人员排期放在首位。
- `UI-PPL-002`：macOS 和 iOS 必须使用同一个 `PeopleScheduleView`。禁止复制平台页面。
- `UI-PPL-003`：人员行必须显示头像、姓名、角色、任务数、进行中数量、P0 数量和折叠按钮。
- `UI-PPL-004`：人员列默认宽度为 `196pt`。日期列宽度必须限制在 `96pt` 至 `360pt`。
- `UI-PPL-005`：密度必须包含紧凑、标准和宽松。默认密度为紧凑。
- `UI-PPL-006`：常规 macOS 时间轴任务条必须使用 SwiftUI `Button`、`.buttonStyle(.plain)` 和原生 `.glassEffect(.regular.tint(...).interactive(), in: RoundedRectangle(cornerRadius: 8, style: .continuous))`；compact 任务条继续使用 `Capsule(style: .continuous)`。Regular timeline Light Mode 的 tint opacity 必须为 `0.14`，Dark Mode 必须为 `0.24`；整条任务条不得使用高饱和大色块。macOS regular pointer density 使用三档 metrics：紧凑 `26pt` visual height / `32pt` hit target / `32pt` lane pitch / `36pt` single-lane row；标准 `30pt` / `36pt` / `38pt` / `42pt`；宽松 `34pt` / `40pt` / `44pt` / `48pt`。iPad 与 iPhone 的 task bar 继续使用 `36pt` visual height 和不得小于 `44pt` 的 external hit target；touch lane pitch 继续为紧凑 `40pt`、标准 `48pt`、宽松 `56pt`。日期 slice 的水平 inset 在 macOS pointer density 下为 `6pt`，touch 下为 `8pt`。标题宽度必须按任务条剩余宽度计算，使用 tail truncation，并 clip 到圆角矩形边界。禁止把 `.buttonStyle(.glass)` 用作最终任务条。禁止纯黑背景、自绘玻璃、渐变、模糊和阴影。P0 徽章使用 `#D92D3A`，P1 徽章使用 `#FFC400`，P2 徽章使用 `#0066FF`，P3 徽章使用 `#5F6368`；priority badge 仅用于表达优先级，状态语义由 `UI-PPL-017` 的独立原生状态控件表达。结构和标题必须保持 WCAG AA 对比度。
- `UI-PPL-007`：已完成任务使用完成状态图标表达。禁止降低整条任务条的文本对比度。状态控件必须使用原生 `Menu`，显示四个状态文字与对应 `TaskStatus.symbol`，当前状态显示原生 checkmark；选择当前状态为 no-op。悬停不得自动打开状态菜单。
- `UI-PPL-008`：任务泳道必须避免重叠。任务排序先使用优先级，再使用状态权重。
- `UI-PPL-009`：横向裁切任务必须把标题吸附到视口可见边缘。完整可见任务必须把标题放回任务起点。
- `UI-PPL-010`：每条泳道最多显示一个路标。路标不得覆盖可见任务。跨周期定位必须先切换周期。
- `UI-PPL-011`：常规时间轴中的任务可以拖到其他人员或其他日期。任务边缘可以调整开始日期或截止日期。紧凑列表中的任务可以拖到其他人员分组；日期通过任务编辑器修改。
- `UI-PPL-012`：人员排期必须支持标题、说明和标签搜索，以及负责人、状态、优先级和标签筛选。
- `UI-PPL-013`：项目偏好必须保存当前日期、横向位置、人员列宽度、日期列宽度、显示密度、折叠状态和视图选择。
- `UI-PPL-014`：人员排期必须提供网格语义、图标按钮标签、键盘焦点、悬停预览和 Reduce Motion 行为。
- `UI-PPL-015`：`compact` 水平尺寸类必须使用按人员分组的纵向任务列表。任务条必须使用 UI-PPL-006 的全宽原生染色玻璃、`Capsule(style: .continuous)` 和单行标题。常规水平尺寸类继续使用人员×日期时间轴。
- `UI-PPL-016`：人员排期模式不得显示重复的 `SummaryStrip`。Regular horizontal-size class 不得在排期工具栏或内容区顶部显示任务/人员统计摘要；Compact horizontal-size class 的任务数量显示在排期内容区顶部，只统计当前周期内的任务。人员分组标题显示各自的任务数量。
- `UI-PPL-017`：任务状态控件必须直接使用 `TaskStatus.symbol` 与共享 `TaskStatus.tint`，静止态只显示一个紧凑 monochrome SF Symbol，不得绘制外环、白色内盘或本地硬编码状态色：`todo` 为 secondary `circle`，`inProgress` 为 blue `circle.lefthalf.filled`，`blocked` 为 orange `exclamationmark.circle.fill`，`done` 为 green `checkmark.circle.fill`；四种状态必须保持统一圆形几何。macOS pointer 的 visual frame 为 `18pt`、glyph 为 `12pt`，任务条左侧内缩 `4pt`，命中区域不小于 `32×32pt`；touch 的 visual frame 为 `22pt`、glyph 为 `15pt`，命中区域不小于 `44×44pt`。状态按钮必须由同一个共享控件同时承载可见 glyph 与原生 `Menu` 命中层，Menu 的透明命中层不得弱化 glyph 的语义色；悬停或键盘焦点仅在符号后显示克制的 neutral 圆形反馈，不得使用状态色背景或大面积染色；Reduce Motion 开启时不做过渡动画。优先级继续由独立 priority badge 表达，blocked orange 与 P0 red 不得合并为同一状态语义。
- `UI-PPL-018`：Planner toolbar 和 PeopleSchedule toolbar 的 action buttons 必须使用 `KshiftCompactGlassButtonStyle`。Visual height 必须为 34pt。Outer hit target 不得小于 44pt。Content 必须使用 primary color。Glass 必须使用 neutral `.glassEffect(.regular.interactive())`。禁止 accent-tinted `.buttonStyle(.glass)` 和 oversized glass container。Schedule toolbar 的 vertical padding 必须为 4pt，minimum height 必须为 52pt。
- `UI-PPL-019`：macOS work area 必须将 vertical wheel route 到 nearest vertical scroll view。Shift + wheel 必须 route 到 nearest horizontal scroll view。Wheel routing 必须保留 precise scrolling deltas。Event handling 必须位于 `KshiftAppKitAdapter`。
- `UI-PPL-020`：Click blank schedule day cell 必须使用 clicked person 和 clicked date 创建 local `TaskDraft`。交互必须打开 `TaskEditorView` 的 `popover` presentation。Regular popover `简约` 参考尺寸必须为 `420pt × 680pt`、`详情` 为 `720pt × 720pt`，compact anchored popover 必须为 `320pt × 520pt`；popover header 提供原生 `简约 / 详情` segmented 切换并保留草稿；简约保留紧凑 Markdown formatting toolbar 并收窄且描述输入视口不少于 `120pt`，详情显示完整 Markdown workspace 并加宽；优先级、状态（状态在优先级下方）、负责人、标签行在两种模式均保持紧凑独立行；regular width 下简约与详情均将全天、开始、结束合并为同一水平行，且不显示“开始”“结束”文字标签；非全天时在开始/结束之间显示紧凑时长标识；compact 或 Accessibility 大字号回退时保持独立行。该交互不得设置 root `editorDraft` 或复用 sheet presentation。
- `UI-PPL-021`：Regular horizontal-size PeopleSchedule 必须隐藏 PlannerView 的 global date navigation row。Schedule toolbar 必须是唯一 date、period 与 filter navigation source；全高 macOS 顶栏在 PeopleSchedule 中不得显示 filter，唯一 filter action 必须保留在 Schedule toolbar；compact 或 iOS 场景同样只允许唯一 schedule toolbar 中的 filter。Schedule toolbar 必须包含 date trigger、period control、density、sort、filter 与 settings；period control 在周/月等互斥范围使用原生 segmented 风格，density 归属右侧视图工具组。日期 trigger 必须打开原生 graphical calendar Popover，不得在水平胶囊中内嵌带上下 stepper 的 DatePicker；Regular 排期工具栏不得显示任务/人员总数或周期统计摘要，也不得用不可交互的统计文案填充剩余空间。The filter action 必须打开 `FilterPopover`，不得复用 clear-selection behavior。Compact horizontal-size class 必须保留 view picker，并只使用一条 schedule toolbar row：上一周期、今天、下一周期、sort、filter 和 overflow menu。Overflow menu 必须包含 period、refresh 和 layout settings。iOS compact 的 overflow menu 必须在顶层提供「项目审计」；从人员排期最多两次点击打开当前项目的只读审计列表。列表必须复用 macOS 的项目审计投影与顺序（FR-HIS-005），支持动态文字换行，不得为入口增加工具栏按钮或周条占用。Compact PeopleSchedule 不得显示 PlannerView compact action bar，并不得显示 duplicate filter action。
- `UI-PPL-022`：Sidebar footer 的 trailing action 必须是 settings gear button。该按钮必须打开 `KshiftAppSettingsView`，该设置表面必须使用 `UI-SET-001` 定义的 native split-view / grouped Form 结构，包含 `排期`、`更新`、`辅助功能`、`关于` 四个分类；禁止将 system accessibility settings 作为 footer button 的直接 action。Button accessibility identifier 必须为 `settings-button`。
- `UI-PPL-023`：Task bar 必须在 pointer hover 450ms 后显示 adjacent preview panel。Preview panel 必须显示 title、status、priority、assignee、date、tags 和 rendered Markdown detail。Preview panel 必须是 read-only，并使用 accessibility identifier `task-preview-<task-id>`。
- `UI-PPL-024`：Task detail 和 task editor 必须使用 shared Markdown workspace，并通过 `实时预览` / `源码` 模式切换；`实时预览` 为默认模式，`源码` 是原始 Markdown escape hatch。Existing task detail 必须打开 editable `TaskEditorView` sheet。完整 sheet 与 quick-edit popover 必须复用同一 Markdown 编辑面。Preview 必须支持 heading、paragraph、bullet list、numbered list、blockquote、divider 和 fenced code block；inline Markdown 必须保留；`详情` mode 必须提供 large editing surface。
- `UI-PPL-025`：Regular task detail 和 task editor sheet：`简约` 为 `680pt × 720pt`，`详情` 为 `900pt × 760pt`。Titlebar 必须使用 classic macOS window structure：`52pt` system-material bar、centered `13pt` semibold `修改任务` or `新建任务` title、leading red traffic-light close control、draggable chrome surface、trailing neutral small `简约` / `详情` segmented control and bottom separator。Close control 必须使用 `28pt` macOS hit target，并只在 hover 时显示 xmark glyph。`简约` mode 必须按原生分组表单顺序显示：首行无边框大号任务标题、保留紧凑 formatting toolbar 且至少 `144pt` 高的紧凑多行描述输入、独立行的优先级、独立行的状态（状态在优先级下方）、负责人、全天/开始/结束排期行与原生标签菜单行。Compact 水平尺寸类、内容宽度不足或 Accessibility 大字号必须回退为垂直 label/control 行。`详情` mode 必须聚焦 Markdown workspace，并提供 header + formatting toolbar + 大编辑视口（regular macOS 至少 `448pt`、compact 至少 `360pt`），并在其下继续提供同一组优先级、状态、负责人、全天/开始/结束与原生标签菜单行；regular width 下简约与详情均将全天、开始、结束合并为同一水平行且行内不显示“开始”“结束”文字标签，非全天时在开始/结束之间显示只读紧凑时长标识；compact / Accessibility 回退时仍保持独立行；不得显示“编辑基于任务版本”等内部元数据行。禁止使用自定义彩色胶囊替代系统控件。Schedule task editor popover regular reference size：`简约` `420pt × 680pt`、`详情` `720pt × 720pt`；compact anchored 为 `320pt × 520pt`，以完整容纳优先级、状态、全天/开始/结束原生控件且无裁切。
- `UI-PPL-053`：胶囊工具栏中的 grouped button 按下/激活态必须使用贴合图标按钮轮廓的 `Capsule`/圆形按压底（Light/Dark 使用系统语义浅填充），禁止使用 `RoundedRectangle` 直角矩形按压背景或矩形阴影。macOS 全高 workspace toolbar 在 board 与 calendar 视图中必须把唯一 filter action 放在 navigation group（原生 borderless button，稳定 identifier `mac-workspace-filter-button`），其余保留日期控件、全局搜索、overflow 与 primary `+ 新建任务`；PeopleSchedule 的唯一 filter 由 Schedule toolbar 提供，WorkList 的唯一 filter 由自身 toolbar 提供，任意视图都不得出现第二个 filter action；`...` overflow 必须与 primary 动作组成清晰视觉组，不得孤立夹在 filter 与主操作之间。搜索聚焦态使用克制的系统 focus ring，只读快照/状态文字不得使用与焦点争抢的 accent 蓝色。
- `UI-PPL-054`：顶层规划视图不得提供表格模式：`PlannerViewMode` 仅含 `people_schedule`、`work_list`、`board`、`calendar`，侧栏、紧凑/常规视图切换器、macOS 规划菜单、快捷键、工具栏与 AX tree 不得再出现「表格」入口或 `sidebar-view-mode-table`。`PlannerViewPreferences` 解码历史 `viewMode=table` 时必须回退到 `.peopleSchedule`，并忽略历史 `viewScrollAnchors` 中的 `table` 条目，同时保留其余有效模式与锚点。Work List 内部的 `WorkListLayout.table` / `WorkTableLayout` 不属于本删除范围。
- `UI-PPL-055`：人员排期、人员过滤与其他人员投影只消费服务端返回的 active Workspace 成员与 active ProjectMember 交集；禁止把任务负责人并集、全局用户目录或 Demo 夹具当成 Workspace 成员。个人 Workspace 仅显示其唯一 Owner，其他用户不得以人员行、成员目录、Assignee 或聚合投影出现；个人项目成员与任务负责人也必须保持为 Owner 或未分配。`未分配` 只是无负责人任务分组，不得计入人数、成员计数、侧栏成员计数或无障碍「N 人」标签；紧凑摘要、矩阵表头、无分配行与成员列表必须使用同一真实成员计数。Demo 模式必须复现同一 Workspace 成员不变量并在非成员指派写入时 fail closed。
- `UI-PPL-026`：Toolbar、planner floating action、board column action、calendar action and macOS menu 的 new-task action 必须打开 `TaskEditorView` popover。禁止 new-task action 使用 sheet。Popover 必须 anchor 到 initiating control or clicked calendar slot/region；只有 menu shortcut 可以 anchor 到 toolbar New Task button。Existing-task quick edit from a schedule task bar, calendar time block/all-day chip, or board task card must follow `UI-EDIT-001`；calendar click must not fall back to the task-detail Sheet. Task-detail sheet 保持完整编辑 surface。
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
- `UI-PPL-040`：Regular macOS PeopleSchedule 不得在窗口 chrome 之后重复绘制项目标题和日期大标题；人员排期必须使用单一内容工具区。工具区 leading 的展示菜单使用单层胶囊统一提供 `时间轴 / 负荷矩阵 / 年 / 月 / 周 / 日 / 日程 / 多日 / 多周`，并保留上一周期 / 今天 / 下一周期、当前范围与任务人数；trailing 顺序为适用时显示的周 / 月周期菜单、密度、排序和设置。Regular PeopleSchedule 必须使用 `ViewThatFits(in: .horizontal)`：宽窗口使用 Navigation → Display → Count → Utility 单行；宽度不足时使用 Navigation + Count 第一行、Display + Utility 第二行。个人只读聚合在窗口级 toolbar 仅剩搜索与只读刷新时，不得渲染空行或单独的搜索行：必须把唯一搜索与只读刷新 overflow 嵌入排期工具区，宽窗口使用 Navigation → Display → Search → Count → Utility 单行；宽度不足时使用 Navigation + Display + Search + overflow 第一行、Count + Spacer + Utility 第二行。Accessibility 大字号允许为嵌入搜索增加必要行，但不得出现只有搜索的空行、横向 ScrollView 或裁切右侧 utility group；所有工具组必须在 1142pt 及更窄窗口可达。项目可写 PeopleSchedule 的窗口级搜索、筛选、刷新和新建保留在系统 toolbar，不得在排期工具区重复绘制；任意场景搜索只允许一个可见实例。窗口 toolbar 与排期 toolbar 的 accessibility identifier 必须全局唯一；AX audit 必须拒绝重复 identifier。
- `UI-PPL-041`：PeopleSchedule 的 `时间轴`、`负荷矩阵` 与 `年 / 月 / 周 / 日 / 日程 / 多日 / 多周` 必须共享同一 selected date、filter、sort、person rows 和 task snapshot。时间轴保留既有任务条、Quick Edit、拖拽改期、人员重分配、状态菜单、路标和键盘/VoiceOver 行为。负荷矩阵必须显示每个人员 × 自然日的任务数，空白格点击创建带当前人员/日期的 TaskDraft，任务摘要点击复用 Quick Edit。日历式视图只按现有任务的计划起止自然日投影，不得伪造小时字段或修改任务事实；所有模式切换不得写入 revision。
- `UI-PPL-042`：Regular macOS 时间轴的多日任务条必须按自然日列对齐，绘制内部日分隔、起止边界和跨度标签；当任务条宽度至少 `220pt` 时显示 `N 天` 或等价范围标签，并按所有可见 trailing label、间距和 padding 求和预留空间，禁止与标题重叠。人员排期任务条不得显示 `P0`–`P3` 优先级文本胶囊，也不得为优先级 badge 预留空间；优先级仅通过任务条底板/色调表达，VoiceOver 仍必须读出优先级；状态图标、标题与跨度标签保持不变。macOS pointer density 的 hit target 不得跨入相邻 lane；hover resize boundaries 必须限制在当前 lane 和任务条可见高度内，不得制造额外纵向留白。日分隔、跨度标签和 resize boundary 不得改变任务事实、拖拽区域或 VoiceOver 标签。Compact 任务条不要求日分隔或往返边界。
- `UI-PPL-043`：Task editor 的 Markdown workspace 必须提供 `实时预览` 与 `源码` 两种模式，界面与无障碍文本不得混用英文 `Live Preview`。`实时预览` 是新建和已有任务的默认模式；`源码` 是原始 Markdown escape hatch。Markdown source 是唯一持久化 truth，attributed presentation 不得写回 `description_markdown`。完整 sheet 与 quick-edit popover 必须复用同一实时预览编辑面。
- `UI-PPL-044`：实时预览模式的非活动 syntax 不得显示 Markdown 控制标记，包括 heading prefix、quote marker、emphasis/strikethrough delimiter、inline-code delimiter 和 link destination。非活动 bullet 可以显示 rendered `•`，但 backing string 必须保持 Markdown `-`；当 caret 或 selection 进入对应 block/span 时，该范围必须显露原始标记，且 selection、caret、IME composition 和 undo stack 不得跳变或丢失。Marker 显隐只能改变 presentation mapping/attributes，不得改变 backing string。
- `UI-PPL-045`：Markdown formatting toolbar 必须位于模式控制下方并作用于当前 selection：有选区时 wrap/replace selection；无选区时插入可继续输入的结构；重复应用同一格式必须安全 toggle off。工具栏至少包含 bold、italic、strikethrough、inline code、heading、bullet list、numbered list、quote 和 link，并按 inline formatting、block formatting、link 三个语义组在 leading edge 紧凑排列，组内间距 `2pt`、组间用原生 divider 与 `8pt` 间距分隔。macOS mode control 必须使用无持久填充胶囊的紧凑文本 Menu（当前中文模式名 + chevron，悬停时提供轻量反馈）；iOS 保留原生 segmented control。字符计数只在内容非空时显示，并位于 header leading 标题之后。Toolbar 不得强制切换到源码，不得把内容追加到文档末尾；切到源码模式时必须以同高的源码提示行占位，禁止整体布局跳动。当父级已经提供编辑 surface 时，toolbar 和 editor 不得再绘制第二层圆角灰底。所有按钮必须提供 accessibility label/help/value，保留 hover/selected 视觉反馈与 macOS keyboard shortcut；macOS pointer hit target 至少 `32pt`，iOS 触控目标至少 `44pt`。
- `UI-PPL-046`：Live Preview parser、marker visibility resolver、display/source round-trip 和 formatting commands 必须位于 shared SwiftUI layer；AppKit/UIKit 不得进入 shared target。macOS 和 iOS 对同一 fixture 必须产生相同 Markdown backing string、syntax spans 和 format-toggle 结果。VoiceOver、Dynamic Type、Dark Mode、Reduce Motion/Transparency 以及 paste/cut/select-all 必须通过。

- `UI-PPL-047`：Task editor sheet 与 anchored task popover（新建/quick-edit）的 Markdown workspace 必须形成单一中性编辑 surface：header、格式工具栏或源码提示行和编辑画布由同一个外层容器承载，子区域不得再添加嵌套圆角背景，描述区外层不得使用 accent tint 玻璃底。空描述在未聚焦时显示可操作 placeholder；获得焦点或输入后立即隐藏，不得与插入光标重叠，也不得依赖失焦才出现或消失。popover、compact sheet、regular detail 与 compact detail 的编辑视口高度必须分别为 `96pt`、`132pt`、`448pt` 和 `360pt`；详情模式不得显示“编辑基于任务版本”静态元数据行；源码模式必须保留与工具栏同高的提示行。
- `UI-PPL-048`：Task editor sheet 与 anchored new-task/quick-edit popover 的字段保持同一套原生 label/control 对齐：主标签列使用固定宽度并将标签左对齐，所有行标签左缘与控件左缘分别共用同一轴线，禁止尾部对齐造成标签左缘参差；首行任务标题必须为无边框大号 `TextField`，不得额外显示“任务名称”标签；描述行使用 shared Markdown workspace。优先级与状态必须使用同一套紧凑平铺分段选择器（同等轨道、选中滑块、字号与热区规则），禁止使用下拉列表：优先级为 P0/P1/P2/P3，逐项使用统一优先级语义色（P0 红、P1 橙、P2 蓝、P3 中性灰）；状态为待处理/进行中/受阻/已完成，逐项使用统一状态语义色（待处理灰、进行中蓝、受阻橙、已完成绿）；两者均以文字与语义色共同区分选项，选中态使用当前值语义色的浅底和描边，禁止所有选项共用同一个蓝色选中态，也禁止用同一颜色混淆不同语义；视觉控制保留原生分段控件的轨道/滑块形态，并通过 `accessibilityRepresentation` 暴露原生 segmented Picker 的组与单选语义；负责人必须使用原生 menu，显示头像、姓名和 chevron；排期必须以 Apple Calendar event inspector 控件表达：`全天` 使用原生 checkbox（macOS）或系统 toggle（iOS），不得改成自定义胶囊；`开始` 与 `结束` 在非全天模式使用原生 compact `DatePicker` 同时显示项目时区日期与 24 小时制时间，在全天模式使用仅日期 compact `DatePicker`。不得出现日期段落/小时段落两行、`不指定 / 时间块` segmented、可编辑 `工时 / 小时 / 天` 单位组或独立时长 `Stepper`/范围摘要；取消勾选全天必须恢复记忆时间块或当前项目时间 15 分钟吸附后的 60 分钟预设，勾选全天必须清空 `time_block` 并保留事件起止日期。Regular sheet 与 regular popover 上优先级和状态各自独立一行且状态位于优先级下方；regular width 下 `简约` 与 `详情` 均将 `全天`、开始与结束控件合并为同一水平行并共用行内垂直中线，行内不显示“开始”“结束”文字标签；非全天时在开始与结束之间显示只读紧凑时长标识（`30min`、`1h`、`1h30min`），全天时用克制的方向分隔符连接起止日期；compact 或 Accessibility 回退时 `全天`、`开始`、`结束` 各自一行并共用固定标签列和控件左缘；regular popover `简约` 为 `420pt × 680pt`、`详情` 为 `720pt × 720pt`，compact anchored popover 为 `320pt × 520pt`；regular sheet `简约` 为 `680pt × 720pt`、`详情` 为 `900pt × 760pt`；`简约` 与 `详情` 必须通过 header/titlebar 原生 segmented 控件切换并保留草稿，简约保留紧凑 Markdown formatting toolbar 并以紧凑多行描述输入呈现（可隐藏实时预览 header），regular 简约描述输入视口至少 `120pt`（Popover）/ `144pt`（Sheet），详情显示完整 Markdown header + toolbar + 大视口，两种模式都保留标题与全部元数据行；事件表单原生控件不得裁切、截断或压缩；compact 或 Accessibility 大字号回退垂直。标签行必须使用原生 menu-row（leading indicator、摘要、trailing `chevron.up.chevron.down`）打开含 checkmark 多选与新建输入的原生 popover，禁止把常驻自定义彩色胶囊作为主标签行；所有控件使用系统 control size，保持同一行垂直对齐和一致高度；负责人菜单的可见内容（头像）必须与优先级/状态分段选择器、DatePicker 的可见左缘对齐，禁止因菜单内部前导 padding 造成可见错位，macOS regular 控件可点击高度至少 `24pt`、compact 至少 `44pt`；行内不得使用自定义圆角边框、阴影或高饱和色块，同一窗口只保留一个主要 accent。

- `UI-PPL-049`：Regular macOS 负荷矩阵必须复用 `model.scheduleDensity` 的 density metrics：macOS pointer compact / standard / comfortable 的基础人员行高分别为 `48pt` / `60pt` / `84pt`，并随 Dynamic Type 缩放；iPad regular 基础行高分别不低于 `56pt` / `64pt` / `84pt`。compact 与 standard 每个单元格最多直接显示 2 条任务摘要，comfortable 最多 3 条；超出上限的任务必须通过原生 `+N` Menu 访问并复用 Quick Edit。矩阵行不得固定为 `84pt` 导致空行或低任务行浪费垂直空间；矩阵滚动容器必须固定 top-leading 初始锚点并在内容小于视口时禁用按内容尺寸判断的垂直回弹，表头与首行必须始终贴齐排期工具区下缘，不得因视口居中、缓冲或回弹在矩阵顶部产生空白；空白格 hover `+`、任务摘要 Quick Edit、拖拽改期/改派、任务语义色、行/列分隔保持不变，且任务摘要与 overflow Menu 不得裁切或重叠。

- `UI-PPL-050`：shared Markdown formatting 必须支持 TODO 与有序 TODO。Toolbar block formatting 组在 bullet / numbered list 旁提供 `待办事项`（已创建 `- [ ] `）与 `有序待办`（已创建 `1. [ ] `、`2. [ ] ` 等递增前缀）命令；对当前行或多行选区应用时逐行写入前缀，再次应用同一命令必须移除完整前缀，在 bullet / numbered / todo / ordered todo 之间切换必须先移除旧列表标记，不得叠加双前缀。`MarkdownLivePreviewDocument` 必须识别无序 `- [ ]` / `* [ ]` / `+ [ ]`（含 `[x]` / `[X]`）与有序 `1. [ ]`（含 `[x]` / `[X]`）任务列表；Live Preview 必须返回对应 active format、保持 backing Markdown truth 与 selection / IME / undo 不变，render `[x]` 为完成态文本。`KshiftMarkdownText` 必须为两类 TODO 渲染可识别的 checkbox 图标，checked 项显示完成态；不得新增独立 Todo 数据模型或持久化合同。
- `UI-PPL-051`：人员排期七种日历式视图必须保持单一视图选择入口与一致的人员排期语义。`年` 显示 12 个 mini-month 并允许点击月份进入 `月`；`月` 使用项目时区与系统首日的 6×7 网格；`周` 显示 7 个可按人员分组的日期列；`日` 必须复用 `UI-CAL-015` 的 Apple Calendar 式日视图工作台，不再按负责人分组；`多日` 显示从选中自然日起的 3 个日期列并按人员分组；`多周` 显示从当前周首日起的 4×7 网格；`日程` 按自然日期分组显示当前月内有任务的日期。`周 / 多日` 的日期列必须按人员分组显示任务，`月 / 多周 / 年` 的单元格直接投影覆盖该自然日的任务，跨日任务在覆盖的每一天可见。上一周期 / 今天 / 下一周期按 `年=1年`、`月=1月`、`周=1周`、`日=1日`、`日程=1月`、`多日=3天`、`多周=4周` 导航；时间轴 / 矩阵继续使用 `周 / 月` 周期。切换模式保留选中日期并持久化，旧偏好可解码。点击日期选择自然日；月 / 多周 / 多日支持进入日视图，年视图点击月份进入月视图。点击任务必须复用 Quick Edit，悬停显示共享任务预览，日期格或人员分组必须是 `moveScheduleTask` 的拖放目标，空白/选中位置可通过 `TaskDraft` 新建任务；不得在周 / 多日 / 月 / 多周 / 年等人员排期视图中实现与时间块合同冲突的小时轨道，`日` 的小时轴严格遵循 `UI-CAL-015`。所有视图必须支持键盘、VoiceOver、Light/Dark、Accessibility Dynamic Type、Reduce Transparency / Reduce Motion，在 1142pt 下完整显示，窄窗口下工具区不得裁切；周 / 多日正文保持可读列宽并允许内部横向滚动。
- `UI-PPL-052`：Markdown Live Preview 必须遵循 Obsidian 式 in-place Markdown 写作逻辑。文本或 selection 每次变化后必须在一个渲染帧内刷新，不得使用 250ms 延迟；字符集合未变化时仅更新 AttributedString attributes，避免整串替换破坏原生编辑/撤销，并支持 `Cmd+Z` / `Shift+Cmd+Z` 恢复 source 与 selection；非活动无序 TODO 与有序 TODO 必须呈现未完成/已完成 checkbox 视觉并隐藏原始前缀，光标进入该行时必须显露 `- [ ]` / `1. [ ]` 原始语法；presentation/source 往返必须保持 `* [ ]` / `+ [ ]` / `- [ ]` 与 `[x]` / `[X]` 原样。无序、有序、待办、有序待办与引用项末尾按 Return 必须按当前缩进续写同类型下一项，有序/有序待办编号递增且待办续项始终为未完成；空列表项按 Return 退出列表，Backspace 在空项或内容起始边界移除完整前缀转为普通段落；工具栏对空文档、空行、当前 caret 或选区应用/取消格式时必须生成合法 Markdown、保持 caret/selection 与 source 等价，不得产生额外换行或孤立 `- []`。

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
- `UI-PIPE-007`：宽屏采用左主右辅：左侧宽主列固定承载当前聚焦节点详情，按当前节点状态/说明 → 该节点阻断与下一步条件 → 该节点核验明细 → 事实来源与图谱证据；右侧窄辅助列固定承载整体交付链路，按总体状态/进度 → 阶段 → 核验步骤 → identity。选择右侧阶段或节点必须同步更新左侧详情，不得把完整阶段/节点流水线放入左主列或把节点详情压缩进右侧窄列。使用紧凑的列表行和对齐的标签/值基线，避免重复状态徽章、重复颜色和四角打桩式留白。同一阻断对应的下一步条件在阻断行内合并呈现，不重复堆叠；正常状态使用中性文字/图标，当前与选择态只使用一个系统 Accent，阻断/风险只保留克制的系统语义色；状态不得只靠颜色表达。
- `UI-PIPE-008`：阶段和节点不得使用横向卡片轨道与连接箭头；改为紧凑的纵向原生列表行，显示 ordinal、标题、状态、规则数量及有效/推断文字标识。节点与结果筛选使用原生 Picker 菜单，保留全部既有 accessibility identifier/label/value；阶段/节点选择、筛选、DisclosureGroup 与 44pt 指针热区必须键盘和 VoiceOver 可达。宽屏保持左侧宽主详情列 + 右侧窄流程辅助列（右侧固定约 300pt，左侧占用剩余宽度且始终更宽），窄屏与 Peek 回退单栏并按“当前节点详情 → 核验/证据 → 整体流程链路”顺序滚动；侧栏内容和事实/图谱不得因固定最小宽度溢出或被裁切。
- `UI-PIPE-009`：只读事实裁决的全部内容仍来自同一个 `DeliveryPipelineSnapshot`；总体状态、阶段、节点、阻断、下一步条件、规则矩阵、证据、truncated/unknown、权限失败、加载/刷新失败和身份变化必须显式呈现，不得因克制样式隐藏关键事实或引入客户端重算/写入动作。

### 7.7 看板与月历

- `UI-BRD-001`：macOS 看板必须消费当前搜索、筛选和排序后的全部任务，不得只显示选中自然日。固定使用 `待处理 / 进行中 / 受阻 / 已完成` 四个状态列，列顺序不得变化；人员排期继续承担按负责人查看职责。
- `UI-BRD-002`：看板水平内容边距固定为 `20pt`、列间距固定为 `10pt`。常规宽度下，当可用内容区能够容纳四列且每列不小于 `280pt` 时，四列等宽铺满，单列宽度限制在 `280pt` 至 `360pt`；可用宽度不足以容纳四列 `280pt` 时，列宽不得低于 `280pt`，并优先让视口内可容纳的最大整列数等宽铺满（1142pt 窗口显示三列、940pt 窗口显示两列、1440pt 窗口显示四列），剩余列整体横向滚动，禁止继续压缩导致卡片竖排或截断。横向滚动必须使用 `viewAligned` 吸附并保留系统滚动指示，避免列贴边或停留在零碎位置。每列内部独立纵向滚动；列标题必须同时完整显示状态图标、文字和任务数，计数徽标不得被视口右边界裁切。
- `UI-BRD-003`：看板卡片必须显示标题、优先级、负责人和计划日期，使用 `UI-CARD-006` 的平铺系统色调卡面；状态由列头表达，卡片不再重复状态徽标。已完成卡片只保留主完成对勾，不得叠加删除线。点击卡片打开任务详情；拖拽卡片到其他状态列必须调用既有 set-status command，失败时不得在本地伪装成功。
- `UI-BRD-004`：Full-height macOS 看板的暗色标题栏与工具栏必须使用系统 `.bar` 和 `KshiftToolbarGroup(surface: .plain)` 语义分组，不得把项目 Tab、日期组、搜索、工具或主操作包成 Liquid Glass 胶囊或绘制亮灰内高光。项目 Tab 在 `.windowTitle` 下使用无描边平面选中态，新建项目 Tab 为带 help 的 `28–32pt` 无边框 plus；Snapshot 入口为无边框文本/图标，不使用玻璃胶囊。看板工具栏按 Navigation → Search → Utility → Primary 排列：日期导航使用清晰 `6–8pt` 组内间距、`60×32` 的“今天”文本 + calendar、`32×32` 前后周期按钮和独立原生 `DatePicker`；搜索使用共享 `WorkspaceSearchField` 的 7pt 连续圆角、轻填充、细边框与 focus ring；筛选必须显示“筛选”文本（不得只有难以辨认的圆形图标）；刷新放入带文字说明的 `ellipsis` overflow 菜单；唯一 primary 为 `.borderedProminent` `+ 新建任务`，带文本、help 与 `toolbar-add-task` / `add-task` 标识，不能与左上角新建项目 Tab 混淆。1142pt 窗口标准字号保持单行；窄宽度或 Accessibility 3 使用 `ViewThatFits` 回退最多两行，无裁切、无重复 AX identifier。本规则覆盖 `UI-GLS-008` 对该看板工具栏的玻璃胶囊约束。
- `UI-CAL-001`：月历必须使用按项目时区和系统首日偏好计算的七日列、六行网格，显示相邻月份日期但弱化其层级。任务按计划起止自然日投影为逐日事件 Chip，多日任务在覆盖的每一天可见。
- `UI-CAL-002`：日期格必须直接显示事件 Chip，不得再以“日期数量徽标 + 下方重复选中日列表”作为主要信息结构。日期格最多展示受可用高度约束的事件数，溢出时显示 `+N`。
- `UI-CAL-003`：桌面日历的 presentation 选择、上一范围、今天和下一范围必须位于唯一 Workspace 工具栏；常规宽度不得在内容区重复绘制第二套导航工具栏。紧凑布局使用单一紧凑工具栏，不增加第二行常驻视图长条。
- `UI-CAL-004`：点击日期格或日期列头选择自然日，点击任务打开任务详情；拖拽任务到其他自然日必须调用既有 move command，失败时不得本地伪装成功。今天、选中日、相邻月份、跨日和任务状态不得只依赖颜色表达，必须提供 VoiceOver 标签和键盘可达控件。
- `UI-CAL-005`：侧栏只保留一个 `日历` 入口；该入口提供 `日 / 三日 / 周 / 月 / 列表` 五种 presentation，并使用原生 Picker/Menu 显示当前选择。首次进入默认 `周`；presentation 必须按 `workspaceID + tabID + projectID` 持久化，切换 Workspace 或 Project 时不得串状态。
- `UI-CAL-006`：`日` 显示选中自然日；`三日` 从选中自然日起连续三天；`周` 使用项目时区与系统首日偏好计算七天；`月` 保留六周网格；`列表` 显示从选中自然日起的连续十四天并按自然日分组。上一范围 / 今天 / 下一范围分别按 1 天、3 天、7 天、1 个月和 14 天导航，今天始终定位到项目时区今天。
- `UI-CAL-007`：日 / 三日 / 周的自然日列必须消费当前搜索、筛选和排序后的任务；带 `time_block` 的任务锚定其 `planned_on` 项目时区自然日，并在同一天的 00:00–24:00 时间轴中以可见时间段呈现，跨午夜块在次日显示 00:00–结束时间的续段，不得跨越两个以上自然日。无时间块任务按 `starts_on / planned_on / due_on` 自然日跨度进入全天带；列表每行必须显示标题、日期、时间范围与时长（或全天/日期范围）、状态、优先级和负责人，无任务时显示清晰空态并提供新建入口。
- `UI-CAL-008`：日历工具栏按 Navigation → Presentation → Utility → Primary 分组：范围导航提供上一范围、今天、下一范围（辅助设置中保留日期跳转），presentation 使用原生 `日 / 三日 / 周 / 月 / 列表` 选择器，Utility 提供搜索/筛选/排序，Primary 只保留一个 `+ 新建任务`。1142pt 标准字号保持单行；窄宽度与 Accessibility 3 通过 `ViewThatFits` 或紧凑菜单回退，不得裁切、重叠或复制既有 AX identifier。
- `UI-CAL-009`：日历多视图必须通过结构测试、范围/投影/偏好单元测试、macOS 与 iOS Debug build、真实 App Before/After 截图和 AX audit：覆盖 Light、Dark、Accessibility 3、1142pt、窄屏、跨月、跨日、DST、首日偏好、空态与项目/Workspace 隔离；触控热区至少 44pt、macOS pointer target 至少 32pt，键盘与 VoiceOver 可定位每一天和每个事件。
- `UI-CAL-010`：日 / 三日 / 周时间轴必须显示 00:00–24:00 小时刻度、当前项目时间指示线、全天带与小时网格；当前时间线只在项目时区今天所在列出现。时间块必须按 `start_minute` 与 `duration_minutes` 定位，重叠块按 lane 分配列宽且不得互相覆盖；15 分钟块保留最小可读高度，标题优先于次要元数据，跨午夜块在次日显示续段。
- `UI-CAL-011`：空白小时格与全天带空白区域必须双击创建草稿任务卡片；双击空白小时格按 15 分钟吸附预填该日期与 60 分钟时间块、保持「全天」未勾选，双击全天带空白预填该日期与「全天」已勾选；单击空白区域不得创建任务。新建任务编辑器 Popover 必须锚定草稿任务卡片的 rect bounds，不得把锚点落到工具栏或写入根 `editorDraft`；草稿卡片在保存后由权威任务卡片替换，取消 / Escape / 外部关闭后与 Popover 同时清理；拖拽时间块移动、拖动上下边缘调整时长、拖拽全天任务加入时段、拖拽到其他日期以及设为全天都必须调用现有 typed `task.update` command（15 分钟吸附），等待 Core/Server 权威快照。冲突、权限失败或非法范围必须显式失败并保留原快照，不得本地伪装成功。
- `UI-CAL-012`：任务编辑器的排期区域必须采用 Apple Calendar event inspector 控件：原生「全天」复选框（macOS 使用 checkbox，iOS 使用系统 toggle）、开始、结束。regular width 下简约与详情模式均必须将全天与开始/结束控件合并为同一水平行，行内不显示“开始”“结束”文字标签；非全天时在开始与结束的时间控件之间显示只读紧凑时长标识（例如 `30m`、`1h`、`1h30m`），暴露 `task-event-duration` AX identifier 与完整中文时长 accessible value，全天时用克制的方向分隔符连接起止日期；compact 或 Accessibility 大字号回退时保持三段独立行。选中全天时仅显示开始/结束日期按钮且不写入 `time_block`；未选中全天时，开始与结束各由一个显示项目时区 `YYYY/MM/DD` 的紧凑日期按钮与一个原生时间下拉 `Menu` 组成。点击日期按钮必须打开原生 graphical `DatePicker` 日历 Popover，选择日期后回填并关闭；时间菜单使用 24 小时制 `HH:mm` 与 15 分钟步进，开始时间提供 `00:00–23:45` 的 15 分钟刻度并保留当前非整 15 分钟值，结束时间提供相对开始时间的 15 分钟步进时长列表，菜单项只显示目标 `HH:mm` 时间并勾选当前值，不得追加 `· 1h30m` 等时长文案；完整时长仍通过控件的 accessible value 表达；菜单打开时必须把当前设置值排在首位并优先定位，再顺延后续值并在末尾回绕较早值，禁止总是从 `00:00` 或最短时长开始。开始/结束共同定义事件区间，结束必须晚于开始，时长按 15 分钟吸附并限制在 15–1440 分钟，跨午夜保留显式次日日期与时间。不得再出现日期段落/小时段落两行、不指定/时间块 segmented、可编辑工时/小时/天或独立时长 Stepper/范围摘要。取消勾选全天必须恢复记忆时间块或当前项目时间 15 分钟吸附后的 60 分钟预设；勾选全天必须清空 `time_block` 并保留可见起止日期；保存后重新打开必须与权威 snapshot 一致；不得新增第三个自定义 `TaskFormSegmentedControl` 或破坏既有优先级/状态分段与固定标签列对齐。
- `UI-CAL-013`：月历日期格必须按时间顺序显示时间块与全天任务，时间块显示起止时间，溢出保持 `+N` 原生 Menu；列表按 `planned_on` / 自然日期分组，显示时间范围、时长、状态、优先级和负责人。列表不得把同一跨日任务按覆盖日重复成多行；跨午夜范围以 `次日 HH:mm` 明示。
- `UI-CAL-014`：时间块交互必须满足 44pt iOS 触控热区、32pt macOS 指针目标和键盘可达；每个时间块、全天任务、日期列与溢出菜单提供唯一 AX identifier，VoiceOver 朗报日期、完整起止时间、时长、状态、优先级、负责人及续段语义；颜色不得是唯一状态线索；时间块与全天任务卡片的底板和左侧色条必须使用优先级语义色（P0 红、P1 橙、P2 蓝、P3 中性灰），状态仅由状态语义图标与文本表达，不得用完成态绿色覆盖 P2 蓝色卡片底板。常态时间块使用低透明度优先级浅底与 3pt 左侧优先级色条，悬停态适度加深，选中或键盘聚焦态使用至少为常态 2 倍的优先级填充不透明度与 5pt 左侧色条并将时间文字提升至主文本对比度；全天卡片同理（常态 2.5pt / 选中聚焦 4pt）；不得显示默认蓝色系统 focus ring、外扩描边或额外边框；必须禁用默认 focus effect 并用局部 `FocusState` 保持键盘可见焦点，Tab、Return / Space 与 VoiceOver 语义不退化。Light、Dark、Accessibility 3、Increased Contrast、1142pt 与窄屏下不得裁切、重叠、降低文字对比度或丢失错误恢复入口。
- `UI-CAL-015`：共享「日历」与人员排期 `.day` 必须使用同一 Apple Calendar 式日视图工作台：左侧为全天带 + 00:00–24:00 时辰表格 + 当前时间线 + 时间块 / 全天任务，右侧为紧凑迷你月历与选中事项的只读表单预览。预览按 Task Editor 同序显示标题、描述 Markdown、优先级、状态、负责人、全天、开始、结束与标签；优先级必须使用独占语义色底板显示 `P0`–`P3` 代码，状态不得复用底板，使用状态语义图标与主文本标签；描述必须用 `KshiftMarkdownText` 渲染而非显示原始 Markdown 文本，点击描述预览必须在预览位置打开同一个 anchored quick-edit Task Editor Popover 修改 Markdown，保存仍走 `UI-CAL-011` 的 typed command，禁止通过根 `editorDraft` 或静默忽略编辑动作。右侧「打开详情」按钮、显式详情动作或双击详情路径打开完整任务详情 Sheet；右侧「编辑任务 / 编辑时间块」按钮继续在按钮上打开同一个 anchored quick-edit Popover。未选择事项时显示「未选择事项」和当前日期摘要；regular macOS 右侧栏常驻 280–320pt，紧凑宽度以 Sheet 或等价方式保留详情预览。
- `UI-CAL-016`：日视图右侧迷你月历必须使用项目时区与系统首日偏好计算按需 5 或 6 周的紧凑网格，省略整周不属于当前月份的末尾空行，收紧头尾留白但保持每个日期至少 32pt macOS 指针目标；显示今天与选中日的高亮，并允许点击日期切换当前日；有任务 / 时间块的日期显示克制标记。迷你月历与详情预览不得挤压左侧时间轴的列宽到不可读，也不得产生重复工具栏、重复 AX identifier、竖排标签或隐藏的错误恢复入口。
- `UI-CAL-017`：共享日历新事件预设必须由创建入口所在视图决定：日视图与三日视图默认非全天（当前项目时间按 15 分钟吸附后的 60 分钟时间段）；周 / 月 / 列表视图默认全天。工具栏通用新建、空态新建和紧凑布局悬浮新建按钮必须共享该预设；空白小时格与全天带单击不得创建任务，双击空白小时格按 15 分钟吸附、默认 60 分钟创建时间块草稿并显示草稿任务卡片，双击全天带空白创建全天草稿卡片；草稿任务卡片必须使用选中聚焦态优先级底板与状态图标，新任务编辑器 Popover 锚定草稿卡片的 rect bounds；保存成功后草稿卡片由权威任务卡片替换，取消、Escape 或点击外部关闭后草稿卡片与 Popover 同时清理。无 `time_block` 的任务按 `starts_on / due_on` 的日期跨度进入全天带，有 `time_block` 的任务按 `planned_on + start_minute + duration_minutes` 进入时辰表格；已有带任务日期范围与时间块的任务必须在事件表单中显示其时间块事件区间，未修改排期直接保存不得丢失原字段，编辑开始/结束日期时间后可写回权威 `task.update` 并在需要时扩展日期范围。日 / 三日 / 周 / 月 / 列表预设、跨午夜、compact / Accessibility 3 与 AX identifier 行为一致。

## 8. 关联合同

UI host 只消费 `kshift-ffi` 的 opaque handle、typed command、bounded snapshot/event 和稳定错误。

- [Protocol Contract](../contracts/protocol-v0.1.md)
- [Local-First Sync Contract](../contracts/local-first-sync-v1.md)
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
- 本地优先游客、登录、加密同步与设备管理：[Feature #598](https://github.com/wyz541/Kshift/issues/598)、[Task #599](https://github.com/wyz541/Kshift/issues/599) 及 #600–#603 交付证据
- 文件化待办、日历与笔记：由 #498 Feature 的交付子 Issue 与 Acceptance #504 提供真实 App、AX、合同与文件镜像证据
- GitHub Source Reader 证据：[Source Reader Evidence](../evidence/source-reader/README.md)
- GitHub 导入、binding 与回填证据：[GitHub Import Evidence](../evidence/issue-252-github-import/README.md)
- macOS/iOS live P0 E2E：`make live-ui-e2e`
- 无障碍证据：[Accessibility Evidence](../evidence/accessibility/README.md)
- 迁移来源：[ADR-0002](../adr/0002-macos-ios-first.md)、[ADR-0003](../adr/0003-native-liquid-glass-boundary.md)、[ADR-0009](../adr/0009-single-day-plan-ui.md)

## 10. 变更和回滚

改变平台范围、共享 UI 入口、本地优先游客与同步体验、三入口信息架构、文件式编辑边界、Liquid Glass 边界或无障碍门禁时，必须先建立 Research 或 Task Issue。

回滚使用 Git 中上一版 Active Spec。回滚不得恢复第二套 app 入口、静默降低无障碍门禁或把已加密个人文档降级为明文。


- `QA-UI-034`：胶囊工具栏与原生 Settings 中心必须通过源结构测试、`ToolbarCompositionTests`、`KshiftUpdateSettingsVisualTests`、macOS / iOS Debug build、真实 App Light/Dark/Accessibility 3 与窄屏截图、外部 AX audit：验证 board/calendar 的 `mac-workspace-filter-button` 与 PeopleSchedule 的 `filter-button` 在各自视图中唯一可达、日期 Popover 无内嵌 stepper、period segmented、排期工具栏无统计摘要、overflow 分组、grouped pressed 使用 Capsule/圆形、More 概览彩色图标行、Appearance 子页语言/主题/强调色与返回工具条；所有 identifier 唯一、无裁切重叠，且主题/强调色偏好跨 Settings 与根视图生效。
- `QA-UI-035`：个人空间 Sidebar 与个人设置必须通过 `WorkspaceIsolationTests`、`WorkspaceDemoClientTests`、`WorkspaceSwiftUISourceTests`、`WorkspaceLauncherVisualTests`、iOS `KshiftProjectTabsUITests`、macOS / iOS Debug build、真实 App Light / Dark / Accessibility 3 截图与外部 AX audit：验证进入个人空间默认激活个人空间主页且不自动打开项目 Tab、旧版本自动项目 Tab 迁移为保留未激活、工作视图与个人设置始终可见且 Sidebar 不含项目分组/项目行/项目空态/项目启动器入口、titlebar `new-project-tab` / 项目启动器可列出并打开/切换当前 Workspace 项目且 titlebar 不显示 `project-switcher`、点击工作视图不新增或切换项目 Tab（有就绪项目只更新当前项目 `viewMode`；无就绪项目显示 `personal-work-view-<mode>` 宿主并复用项目工作视图同一 `PlannerView` 工具栏与 `BoardView` / `WorkListView` / `PeopleScheduleView` / `CalendarView` 真实组件，只切换为当前个人 Workspace 的只读跨项目聚合数据源，禁止第二套列表/卡片模板）、聚合状态覆盖加载/无项目/无任务/全部失败/部分失败/刷新且切换 Workspace 立即清空旧快照、项目级写入口在个人聚合模式隐藏或禁用、显式打开个人项目时应用当前个人工作视图模式、无可访问项目时显示 launcher 空态、受限项目仅显式打开时显示权限拒绝、团队 Sidebar 无回归；个人设置打开原生 Settings、管理个人空间入口可用、无活动项目时排期页有说明、About 显示个人空间与时区、所有 identifier 唯一且无裁切重叠；Demo 模式下任意 `KSHIFT_ACTOR_ID` 都能读取个人 Workspace 可访问项目而受限项目仍按权限拒绝。
- `QA-UI-036`：Workspace 成员权威语义必须通过 `WorkspaceDemoClientTests`、`WorkspaceIsolationTests`、`WorkspaceSwiftUISourceTests`、`PeopleScheduleTests`、真实 PostgreSQL `workspace_integration`（可配置 `TEST_DATABASE_URL` 时不得跳过）、macOS / iOS Debug build、真实 macOS Light / Dark / Accessibility 3 截图与 AX audit：验证个人 Workspace 仅 Owner 一人且不出现非 Owner 人员/任务/Assignee、未分配不计人数、Demo 任意 actor 保持同一不变量、服务端 ProjectSnapshot.people 为 active WorkspaceMember ∩ active ProjectMember、团队 Workspace 成员邀请/接受经服务端事务写入 `workspace_member` 并在后续快照与数据库查询中可读、移除成员保护活跃任务指派、直接 SQL 写入个人非 Owner 成员或非 Workspace ProjectMember 被 PostgreSQL 拒绝；所有 Workspace 成员写入口不得由客户端伪造成功；Workspace Management Tab 还必须通过原生可编辑 General、个人空间 CTA 与团队链接邀请 composer 的真实走查，验证 Personal 不伪造成员、团队邀请接受经服务端权威成功（旧 upsert 兼容测试保留）、失败保留状态且 UI 不伪装成功。
- `QA-UI-037`：首次个人空间设置引导必须通过 `WorkspaceIsolationTests`、`WorkspaceSwiftUISourceTests`、`WorkspaceLauncherVisualTests`、macOS / iOS Debug build、真实 App 首次启动截图与外部 AX audit：验证全新 defaults 首次进入可编辑个人 Workspace 时显示原生引导并正确预填名称/颜色/主题；修改名称、颜色、主题并「开始使用」后仅经 `workspace.update` 权威成功才写入完成态并进入主页，Workspace Switcher、个人空间 Tab、titlebar 与 Settings 同步显示新名称且不出现硬编码旧名；非法名称、命令冲突/权限失败和空态保持引导打开且保留草稿；「稍后设置」不调用写命令但持久化本机完成态；同一 actor 二次启动不重复出现、不同 actor/重置 defaults 独立判断；团队、legacy/不可编辑、无 Workspace 与 bootstrap 失败不误展示。验证 Light / Dark / Accessibility 3、1142/940 宽度下原生 Form 无裁切重叠、所有 `personal-onboarding-*` identifier 唯一且有可读 label/value，无渐变/玻璃卡片/营销样式，并回归个人空间主页、Switcher 与项目入口。
- `QA-UI-038`：Notion 式页面操作引导必须通过 `WorkspaceIsolationTests`、`WorkspaceSwiftUISourceTests`、`WorkspaceLauncherVisualTests`、`ToolbarCompositionTests`、macOS / iOS Debug build、真实 App 自动 Popover AX audit、关闭引导后的上下文提示截图与外部 AX audit：验证首次设置完成/跳过后自动显示 5 项快速上手 Popover、`n/5` 进度与唯一 identifier；真实成功事件自动打勾、失败/取消不倒勾、手动 Checkbox 可切换；项目打开、视图切换、新建 Todo、完成 Todo、任务行选择/快速编辑的自动记录；动作路由在个人聚合只读语义下不伪造完成，只进入项目启动器/看板/新建编辑器；关闭后不再自动弹出但可从 `?` 重开且保留进度；不同 actor 独立；个人主页、聚合视图与具体项目的 9 类 surface 提示条文案准确（尤其个人聚合看板必须说明只读并指引打开具体项目）、仅显示一次、切上下文不残留、guide Popover 打开时提示条隐藏；Light / Dark / Accessibility 3、1142/940 与 compact 无裁切重叠、无渐变/玻璃卡片/强制全屏遮罩，全部 identifier 唯一且可读。
- `QA-UI-039`：页面内 Settings / Workspace Management utility Tab 必须通过 `WorkspaceModelTests`、`WorkspaceSwiftUISourceTests`、`WorkspaceLauncherVisualTests`、macOS / iOS Debug build、真实 App 截图与外部 AX audit 验证：从 Workspace Switcher、侧栏齿轮/个人设置入口与 Settings 内管理工作区入口打开或激活唯一 utility Tab，不出现 sheet/嵌套 sheet/模态完成工具栏；utility 与项目 Tab 共存、去重、关闭、重启与切换 Workspace 恢复、旧偏好无 `utilityKind` 兼容、项目操作不会原地转换或污染 utility Tab；`workspace-tab-settings` 与 `workspace-tab-management`、`new-project-tab`、`project-tab-*` 标识唯一；Light / Dark / Accessibility 3、1142/940 与窄屏下无裁切、重叠或上下文丢失。
- `QA-UI-040`：Notion 式 Workspace 设置编辑与链接邀请管理必须通过 `WorkspaceIsolationTests`、`WorkspaceDemoClientTests`、`WorkspaceSwiftUISourceTests`、`WorkspaceLauncherVisualTests`、macOS / iOS Debug build、真实 App 截图与外部 AX audit 验证：General 名称带可见原生编辑边界、颜色为命名 Picker，保存/撤销常驻且仅在草稿与权威 snapshot 不同时启用，保存成功同步所有入口、撤销恢复权威值、非法输入/版本冲突保留草稿并显示中文错误；个人空间说明仅本人使用并提供「新建团队工作区…」与可管理团队「打开 <name> 并邀请成员」入口，切换或创建后直接打开 Management Tab；团队 Owner/Admin 可生成 7 天、单次、可撤销链接，创建后只展示一次原始链接并支持复制/系统分享，列表可看到状态并撤销，Admin 仅能生成 Member/Guest 链接；页面不得有联网成员搜索/候选直接添加主路径；Light / Dark / Accessibility 3、1142/940 无裁切重叠，标识唯一且可键盘/VoiceOver 操作。
- `QA-UI-041`：Sign in with Apple 与链接接受闭环必须通过 `WorkspaceDemoClientTests`、`WorkspaceIsolationTests`、`WorkspaceSwiftUISourceTests`、`WorkspaceLauncherVisualTests`、真实 macOS/iOS App、外部 AX audit 与可配置 Apple Developer 配置验证：未登录受邀者打开邀请深链时可看到目标提示并通过 AuthenticationServices 原生 Sign in with Apple 登录；成功、取消、网络失败、JWKS 不可用、nonce 重放、过期/撤销/已接受/并发接受均显示明确可恢复状态；Apple subject 稳定、Private Relay 合法、已认证账号显式关联与跨用户冲突 fail closed、禁止邮箱自动合并；接受成功只在权威快照出现新成员，不自动写 ProjectMember；个人 Workspace 无邀请入口；Light / Dark / Accessibility 3、窄屏、键盘/VoiceOver 与 AX 0 issue / 0 duplicate / 0 missing；真实 Apple 配置不可用时明确记录未运行。
- `QA-UI-042`：桌面缩窗移动模式必须通过纯模型测试、SwiftUI 源码/集成测试、视觉夹具、全量 `swift test`、macOS / iOS Debug build、`./scripts/check-r0.sh`、Capability / Platform / Reverse coverage 与真实 macOS Debug App 外部 AX audit：验证 desktop 初始、`≤768pt` 进入 mobile、`≥800pt` 返回 desktop、`769...799pt` 滞回；实际窗口在进入 mobile 后切到 `402×874pt`（或按可见高度 clamp）并锁定最小宽度 `402pt`，拉宽过 `800pt` 可恢复桌面尺寸；在 `1180×800`、`768×874`、`402×874`、`800×800` 的 Light / Dark / Accessibility 3 下，Launcher、Settings、Workspace Management、Work List/Board、Calendar 与 People Schedule 均使用 compact 壳层，无裁切、重叠、竖排标签、关键元数据截断、重复 AX identifier；跨断点保留 Workspace/Tab/路由、搜索、版本化表单草稿与滚动锚点，仅 Popover/临时菜单/未固定侧栏可重置；移动模式高频控件 hit target 至少 `44×44pt`，Hover/右键动作有显式可达替代；必须单列未运行的真机安全区、软键盘、真实手势、DPR/GPU 与 App Lifecycle，不以桌面缩窗替代真机通过。
- `QA-UI-043`：iOS 移动壳层重构必须通过 `KshiftAdaptiveLayoutTests`、`WorkspaceSwiftUISourceTests`、`WorkspaceModelTests`、`WorkspaceLauncherVisualTests`、`ToolbarCompositionTests`、macOS / iOS Debug build、`./scripts/check-r0.sh`、真实 macOS Debug App 窗口走查与外部 AX audit：在 `402×874pt`（按屏幕 clamp）验证独立 iOS 壳层无桌面 ProjectTabBar/全高 sidebar/window toolbar/堆叠玻璃胶囊；顶部 Navigation Bar 左侧项目上下文为无底板单行身份（28pt 彩色圆角方形 SF Symbol 图标 + 项目/工作区名 + chevron，不显示第二行次级文案），右侧仅搜索与一个 Overflow 组成紧凑悬浮 Liquid Glass 胶囊，搜索激活时替换为同风格 inline search capsule，utility 完成栏保持悬浮胶囊；底部 Tab Bar 为紧凑悬浮 Liquid Glass 胶囊并唯一承载待办/日历/看板/排期切换；PeopleSchedule 使用悬浮 Liquid Glass 胶囊级单行日期导航 + 7 日日期条 + 分组人员 inset grouped rows，Board 使用悬浮 Liquid Glass 胶囊级单列状态 segmented + 任务行，Calendar 顶部日期导航使用同样的悬浮胶囊工具栏，待办使用 TickTick 式分组任务流，Calendar 保持固定时辰 gutter 且日/三日/周/月/列表均可用，设置/管理工作区以原生 NavigationStack sheet 打开；新任务/任务详情在 mobile 使用专用移动编辑面 + modal sheet + Cancel/Save，标题/描述聚焦时显示键盘上方上下文 toolbar 与一/二级菜单，Markdown 命令可实际应用，主创建入口唯一；所有关键目标 ≥44pt，Light / Dark / Accessibility 3 无裁切、无竖排、无重复状态胶囊、无重复 AX identifier；AX audit 为 0 issue / 0 duplicate / 0 missing；真机安全区、软键盘、真实手势、DPR/GPU 与 App Lifecycle 仍未运行并单列原因。
