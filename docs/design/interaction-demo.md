---
slug: /design/interaction-demo
title: Kshift 全局交互可行性 Demo
type: design
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Interaction
  - Demo
  - Acceptance
  - macOS
  - iOS
  - Windows
description: 说明 Kshift 全局交互可行性 Demo 的使用方式、覆盖场景、验收记录和维护边界。
---

# Kshift 全局交互可行性 Demo

> 结论：该 Demo 是交互改动的共同参照物，用于在实现前和 PR 评审前验证布局、状态、平台差异和恢复路径。它不是生产实现，也不替代 Local App、真机、VoiceOver 或生产服务证据。

## 1. 权威与关系

- 交互规则权威：[KS-UI](../specs/ui.md)
- 视觉方向：[Kshift iOS 视觉方向](ios-visual-direction.md)
- 长期讨论：[Discussion #321](https://github.com/wyz541/Kshift/discussions/321)
- 个人空间讨论：[Discussion #362](https://github.com/Nea541/Kshift/discussions/362)
- 个人时间块 Research：[#363](https://github.com/Nea541/Kshift/issues/363)
- 跟踪 Feature：[#322](https://github.com/wyz541/Kshift/issues/322)
- 交付 Task：[#323](https://github.com/wyz541/Kshift/issues/323)
- Acceptance：[#324](https://github.com/wyz541/Kshift/issues/324)

Demo 不新增规则。Demo 与 Active Spec 冲突时，以 Active Spec 为准，并修复 Demo。

## 2. 打开方式

在仓库根目录启动本地静态服务器：

```bash
python3 -m http.server 8766 --bind 127.0.0.1
```

打开：

```text
http://127.0.0.1:8766/docs/design/kshift-interaction-demo.html
```

页面不加载 CDN、字体、图片或网络 API。验收记录保存在浏览器 `localStorage` 的 `kshift-interaction-demo-v1` 键中。

### 2.1 GitHub Pages 托管入口

静态 Demo 同时托管到 GitHub Pages，作为整体视觉交互架构与功能验收的统一入口：

- 验收入口：<https://nea541.github.io/Kshift/>
- Demo 直达：<https://nea541.github.io/Kshift/kshift-interaction-demo.html>
- 发布工作流：`.github/workflows/interaction-demo-pages.yml`

根路径 `index.html` 会自动跳转到交互 Demo。`main` 上 `docs/design/**` 变化后自动发布；需要验证未合并分支时，可手动运行 `Interaction demo Pages` workflow 并从指定分支部署。

GitHub Pages 只保存静态 fixture、交互状态和本地验收记录。它不接入生产服务，也不替代 Local App、真机、VoiceOver 或真实事务证据。

### 2.2 外围工具栏与画布占比

Demo 的外围工具栏需要为主界面让出空间：

- `lab-header` 与单行 `scenario-strip` 合计在桌面和窄屏均不得超过 90px；当前实测为 83px。
- 品牌 mark 为 26×26px，标题保持单行；元信息在 1180px 以下隐藏，标题副本在 640px 以下隐藏。
- 外围控件高度为 28px；设备内部 iPhone 触控目标仍保持至少 44×44px。
- 场景入口始终保持单行，窄屏通过横向滚动访问其余入口，不允许换行撑高页面。
- `device-frame` 宽高使用视口减去紧凑外围占用，桌面不得依赖大于视口的 `min-height` 制造空白。当前 1280×800 主画布为 1260×700，1440×900 为 1368×800。
- iPhone 预览以当前默认测试机型 iPhone 18 Pro 的逻辑视口 `402×874pt`（`1206×2622px @3x`）为基准；保留 `7px` 外框后，`device-frame` 外尺寸为 `416×888px`，内部内容视口固定为 `402×874px`，不随浏览器高度压缩；空间不足时由 `.lab-stage` 滚动。
- 验收视口至少覆盖 1280×800、1440×900、窄屏和 XXXL；页面本身不得产生文档级横向或纵向溢出。

这些都是静态 Demo 的可行性约束，不代表真实 App 或真机已完成同样的尺寸验收。

### 2.3 需求摘要层级

需求工单摘要不得拆成多个等权卡片，也不得在工具栏和内容区重复展示同一总量。使用固定在主工作区底部的 Finder 式状态栏：

- 工具栏只保留搜索与筛选，不显示结果总数、同步时间或 Revision 调试字段。
- 状态栏左侧显示当前范围总量、完成率进度和百分比。
- 状态栏右侧显示已完成、待评审、受阻三个可执行状态计数。
- 状态计数使用色点、标签和数字，不重复装饰图标。
- 搜索和筛选必须同步刷新总量、进度和所有状态计数。
- 窄屏或 iPhone 允许上下分区，但不得横向裁切。

### 2.4 Apple 设计语言落地

Kshift 的产品界面按 Apple 平台的高标准表达，而不是照搬 Web dashboard：

- 内容优先：首屏不放置 KPI 卡片墙，不在工具栏和内容区重复同一数字；同步时间与 Revision 只保留在侧边栏快照上下文中。
- Full-Height Navigation Sidebar：macOS 侧边栏从窗口顶边贯穿到底边；traffic lights 与唯一折叠按钮位于侧边栏顶部的同一水平基准线，右侧项目 Tabs 从工作区边界开始。
- 左右布局：左侧是全高导航侧边栏，右侧是工作区；不设置第三列 inspector。主工作区与侧边栏在窗口顶边对齐。
- 左侧导航层级：项目选择位于顶部；中部按“固定导航 → 收藏”分组纵向排列，当前团队作为固定导航的二级信息，底部固定 personal profile row。
- 导航条目对齐：同一层级统一图标列、文本起点、左侧内边距和水平中心线，不允许双行副标题或不同高度破坏基线。
- 导航条目状态：选中态使用全圆角半透明浅灰胶囊，图标与标签同为强调色；未选中态无背景并使用中性灰图标与高对比主文本。
- 单一工具栏：工具区只属于右侧导航项内容，承载展示形态、搜索/筛选、低频菜单和全局动作；`新建` 固定在工具区 trailing edge。折叠侧栏后窗口控制键与折叠按钮保持可见。
- 紧凑密度：macOS 工具栏视觉高度保持 32px，常规控件 28–30px；iPhone 触控目标仍保持至少 44×44px。搜索框宽度限制在 220–280px，使用低对比填充，不得重新扩张为页面中心的大胶囊。
- 控件语法统一：列表/看板/日历/四象限使用 text-only segmented control；筛选、刷新和显示选项统一为 14px、1.5 stroke 的单色图标；只有 `新建` 使用 accent-filled primary action。
- 克制装饰：普通工具栏操作使用无边框 icon button，仅在 hover / focus / pressed 时显示系统反馈；不得为单个 secondary action 添加独立描边按钮或多套胶囊容器。
- macOS 单行工具区：个人计划把矩阵提示与日 / 周 / 月粒度放在左侧，把时间导航、刷新、设置和新建放在右侧；不得再出现第二行个人工具栏、重复的“排期”视图 Tab 或空白工具条。当前范围由内容区标题表达。
- iOS Liquid Glass：顶部、周历辅助条和底部三个操作岛使用半透明材质、背景模糊、边缘微高光和轻投影；不得退化为全宽实底导航栏。
- iOS 顶部导航：左侧独立 44pt 圆形上一月按钮，中间为月份主标题与弱化年份副标题，右侧独立 44pt 圆形视图/列表入口；三者保持对称留白。
- iOS 日历辅助条：顶部导航下方紧贴一周双历信息带，左侧显示 ISO 周数，右侧为 `M / T / W / T / F / S / S` 星期缩写以及公历日号、农历双排信息。
- iOS 底部操作：左侧 52pt 日期圆钮动态显示今天并可一键回到今天；中间胶囊包含日历、收件箱/提醒、全局搜索；右侧独立 52pt 创建圆钮，打开 bottom sheet。
- iOS 菜单：项目切换、刷新、下一范围、统计、日 / 周 / 月、筛选和业务对象入口收敛到右上列表菜单，不占用主工作区。
- iOS Sheet 表单：使用新版 iOS 创建 header：左圆形关闭、中 `Event / Reminder` 胶囊分段、右圆形主操作；不得使用文字取消/添加、可见大标题、底部保存栏或网页式字段行。标题为空时圆形勾选保持禁用。
- 原生结构：主内容使用扁平列表、分隔线和 hover/selection，不使用层层嵌套的卡片容器。
- 材质与颜色来自系统语义：使用 Apple system blue、system grouped background 和系统绿 / 橙 / 红 / 紫；侧边栏、工具栏和底部状态栏使用半透明材质。
- 图标统一使用 SF Symbols 风格的线性 SVG：1.5–1.6 stroke、圆角端点、16–20px optical size，不使用字符符号充当导航图标。
- 交互控件提供 hover / focus / pressed 反馈，并统一使用轻微缩放、系统强调色和平台圆角。
- 状态信息遵循 Finder 习惯：总量、完成率和状态计数固定在底部状态栏，不占据内容首屏。
- 排版遵循 8pt 网格，正文与辅助信息保持清晰的主次关系；桌面与 iPhone 均保留键盘、触控和减少动态支持。
- Demo 验收至少检查亮色、深色、窄屏和 iPhone 状态栏安全区。

## 3. 可分享的初始状态

URL 参数用于把验收现场直接恢复到指定状态。

| 参数 | 值 | 作用 |
| --- | --- | --- |
| `platform` | `macos`、`iphone`、`windows` | 切换平台布局 |
| `theme` | `light`、`dark` | 切换亮色或深色 |
| `project` | `Launch Room`、`Customer Follow-up`、`GitHub 项目中枢` | 选择当前团队项目及对应成员 |
| `object` | `personal`、`people`、`issues` | 选择左侧业务对象 |
| `mode` | `personalDay`、`people`、`peopleTimeline`、`workList`、`board`、`calendar`、`quadrant` | 选择当前对象的展示形态 |
| `view` | 同上 | 兼容旧链接；建议新链接使用 `object` + `mode` |
| `scenario` | `personalDay`、`quadrant` | 直接打开个人时间块或需求工单四象限验收场景 |
| `space` | `personal`、`team` | 兼容旧链接的内部视图提示；界面不再显示空间分段控件 |
| `granularity` | `day`、`threeDay`、`week`、`month`、`list` | 选择个人排期粒度 |
| `page` | `schedule`、`stats`、`detail` | iPhone 个人计划底部导航初始页 |
| `composer` | `open`、`detail` | 直接打开新建时间块 popover 的简要或详情模式 |
| `kind` | `event`、`reminder` | 与 `composer` 配合，选择 Sheet 顶部的 Event 或 Reminder 分段 |
| `menu` | `open` | 直接打开 iPhone 个人计划右上角列表菜单 |
| `search` | `open` | 直接打开 iPhone 个人计划全局搜索面板 |
| `date` | ISO 8601 自然日期 | 选择个人排期日期 |
| `block` | 时间块 ID | 选中并突出显示指定时间块 |
| `matrix` | `open` | 直接展开“类型 × 紧急度”提示浮层 |
| `sidebar` | `collapsed` | 以折叠侧边栏状态打开 |
| `text` | `large`、`xxxl` | 模拟大字号和超大字号 |
| `motion` | `reduce` | 模拟减少动态 |
| `offline` | `1` | 模拟离线快照 |
| `overlay` | `source`、`workflow`、`preview`、`conflict`、`new-task`、`pipeline` | 直接打开关键浮层 |
| `acceptance` | `open` | 打开验收清单 |

示例：

```text
?platform=iphone&object=issues&mode=workList&text=xxxl&theme=dark
?platform=windows&object=issues&mode=board&text=large
?object=people&mode=peopleTimeline&sidebar=collapsed
?overlay=workflow&theme=dark
?overlay=pipeline
?overlay=conflict&acceptance=open
?scenario=personalDay&granularity=threeDay&platform=macos
?scenario=personalDay&granularity=week&platform=macos
?scenario=personalDay&granularity=list&platform=macos
?scenario=personalDay&granularity=month&platform=iphone&theme=dark&text=xxxl
?scenario=personalDay&matrix=open&platform=macos
?scenario=quadrant&platform=macos
?object=issues&mode=quadrant&platform=iphone
```

## 4. 正交导航与折叠兜底

Demo 采用两层正交导航：

1. **左侧业务对象层**：个人时间块、人员排期、需求工单，以及 Source Reader、交付驾驶舱、项目审计等上下文工具。
2. **顶部展示形态层**：人员排期提供“负荷矩阵 / 时间轴”；需求工单提供“列表 / 看板 / 日历 / 四象限”。

侧边栏采用 full-height 结构：窗口控制键与折叠开关在窗口顶栏同一水平线上，侧边栏背景延伸到窗口顶边；右侧项目 Tabs 与工作区左边界对齐。项目下拉列表紧随窗口控制行。

macOS 个人计划只使用一条内容工具栏。矩阵筛选与日 / 三日 / 周 / 月 / 列表粒度位于左侧，时间范围导航、刷新、设置和新建位于右侧；所有控件共享同一中心线。原 `personal-toolbar` 第二行已移除，矩阵浮层脱离工具栏定位，因此 iPhone 菜单入口仍可复用同一弹层。

导航内容按两级固定分区排列：`固定导航` 包含个人时间块、人员排期、需求工单及当前团队；`收藏` 包含 Source Reader、交付驾驶舱、项目审计和工单流水线。所有顶层条目使用统一的 `20px` 图标列、`10px` 左内边距、单行 18px 标签和 38px 行高。选中项为 `999px` 全圆角半透明浅灰胶囊，图标和标签均为系统强调色；未选中项无背景，图标中性灰、标签保持高对比。侧边栏收起后，顶部自动出现当前业务对象下拉框，窗口控制键和折叠按钮保持原位。

联动规则：

- 切换项目下拉会同步项目 Tabs、团队成员、人员排期和需求工单；个人时间块与当前个人选择保持不变。
- 点击当前项目团队成员会过滤当前主画布，并在工具栏显示可清除的成员条件。
- 全局“新建”提供“新建需求工单”和“新增排期任务”两个入口。
- 需求工单和人员排期共享负责人、开始日期和截止日期。
- 将待排池事项拖入人员/日期单元格，或编辑工单日期后，需求视图与排期视图同步更新。

## 4.1 个人空间与时间块

`?scenario=personalDay` 打开个人用户的默认空间原型。该视图用于讨论和验收个人计划，不修改生产任务模型。

- 左侧顶部是项目下拉列表；“个人时间块”在业务对象列表中始终置顶，不因团队项目切换而消失或重置。
- 个人时间块使用独立 fixture，不出现在团队需求工单、人员排期、项目统计或 GitHub 上下文中。
- 个人排期提供 `日 / 三日 / 周 / 月 / 列表` 五种粒度：日、三日、周显示 06:00–24:00 小时轴与当前时间标记；月显示月历时间块；列表按自然日期分组显示所有筛选后的时间块，此时时间范围导航禁用。
- 时间轴中的时间块可拖拽到其他日期或小时；重叠或超出 24:00 的移动会被阻止并提示。
- 点击小时空白创建时间块，可填写标题、日期、开始时间、时长、活动类型和紧急度；点击时间块或列表行进入详情。
- 活动类型只决定背景色：专注、沟通、恢复、个人、整理。
- 时间块用独立角标 `!!`、`!` 提示高紧急度；列表和详情使用“紧急 / 重要 / 常规”文字标签，不依赖颜色唯一表达。
- “类型 × 紧急度”矩阵不常驻占位；页头“矩阵提示”按钮展开浮层，浮层按当前范围计数，点击单元格后时间轴、排期统计和底部摘要同步过滤。
- 矩阵浮层不改变时间轴画布宽度；有筛选时按钮回显“专注 × 紧急”等当前组合，并提供清除入口。
- “排期列表”不再作为右侧长列表常驻，而是收敛为统计模块：已规划时长、目标进度、紧急度分布、活动类型分布和日期分布。
- iPhone 顶部采用紧凑主栏与右上角当前视图入口：左侧 44pt 导航圆钮打开项目与业务对象菜单，中间为单行月份标题与弱化范围副标题，右侧 44pt 胶囊按钮直接显示当前时间块视图（如 `周 ⌄`）；点击后打开唯一菜单，集中承载时间范围与 `日 / 三日 / 周 / 月 / 列表` 视图选项。日期条直接位于顶栏下，不再额外插入常驻五段视图长条，也不再使用大号月份堆叠头部。
- iPhone 日期条取消白色卡片外框：日、周视图展示 ISO 周号 + 七日日期，三日视图展示与时间轴列对齐的三日日期，月视图隐藏独立日期条并由月历直接承载；选中日使用系统强调色圆钮，有事件日期显示小圆点，农历保留在无障碍标签中。
- 日、三日、周时间轴采用 TickTick 式布局：时间刻度留在浅色左侧 gutter，日列放在单一圆角白色内容表面；周视图在窄屏内完整显示 7 列，时间块只保留标题和类型色，低优先级元数据隐藏以避免压缩与截断。
- 月视图在 iPhone 使用 6 条圆角周带、日期圆钮和活动类型色条；点击日期直接进入该日时间轴。列表视图使用按日期分组的白色卡片，标题居左、时间范围居右并使用强调色。
- iPhone 底部使用单一浮动四指 Tab Bar：`日程 / 统计 / 四象限 / 搜索`，每项同时提供图标、短标签与至少 44pt 热区；`日程` 代表个人时间块页面，选中任意 `日 / 三日 / 周 / 月 / 列表` 粒度时都保持选中；选中态只使用一个系统强调色，并支持 `←` / `→` 切换。独立强调色 FAB 位于 Tab Bar 上方右侧，打开现有 bottom sheet；详情与统计页隐藏 FAB。
- 个人时间块的 `日 / 三日 / 周 / 月 / 列表` 统一由右上角当前视图入口的单一菜单切换，入口短标签与菜单选中项同步；该菜单同时承载“上一个 / 今天 / 下一个”时间范围导航。底部 Tab Bar 只承担顶层页面切换，不再提供重复的“列表”Tab；左上菜单只保留项目、业务对象、筛选、刷新、今天等上下文与动作，不再重复“统计”页面入口。
- iPhone 四象限采用 2×2 白底卡片：每格使用带编号的象限色头、计数和紧凑任务行，隐藏重复轴向标签与冗余元数据；顶部仅保留导航/更多按钮与一行摘要，规则可展开；底部保留需求工单视图 Tab Bar 与新建 FAB。
- iPhone 隐藏原项目 Tabs、第二行工具栏和整行导航条，让日期条、时间轴、月历、列表、四象限和详情占满顶部与底部操作区之间的内容高度。
- 材质只用于顶部圆形按钮、浮动 Tab Bar 与弹出菜单；核心表单、时间块和四象限卡片保持实色内容表面，避免彩底毛玻璃和层层嵌套的悬浮卡片。
- 桌面端 `新建时间块`打开锚定按钮的 Popover；iPhone 使用带拖拽手柄、遮罩和下滑关闭的 bottom sheet。iPhone Sheet 不自动弹出键盘，用户点按标题后进入编辑。
- Bottom sheet 使用新版 iOS 创建 header：`X` 关闭圆钮、`Event / Reminder` 胶囊分段、勾选主操作圆钮；不显示可见大标题。
- 标题为空时勾选圆钮禁用；输入标题后变为系统蓝色主操作。`Event / Reminder` 可切换并同步无障碍选中状态。
- 表单使用 inset grouped rows：标题与描述一组，活动类型与紧急度一组，日期 / 开始 / 时长一组；`composer=detail` 追加标签和可见性。
- 活动类型使用系统胶囊选择，紧急度使用三等分 segmented control；日期和时间使用原生 input/select，不额外绘制 Web 式边框。
- 点击遮罩、向下拖动或按 `Esc` 关闭；所有 iPhone 表单控件和导航触控目标保持至少 44pt。
- 矩阵按钮打开类型 × 紧急度浮层；刷新提供可见反馈。
- 个人计划底部四 Tab 获得焦点时支持 `←` / `→` 切换；网格、月历与列表内的滚动区域保留自身滚动手势。
- iPhone 点击时间块会进入详情页；详情页完整显示日期、时间、时长、类型、紧急度和可见性。
- 切换粒度和项目时，个人数据保持独立；团队工作列表和成员 roster 只反映当前项目，不会出现个人时间块。
- 需求工单四象限 Review：重要性按 P0/P1（紧急/高）判定，紧急性按已逾期或 3 天内到期判定；未完成任务分组为“重要且紧急 / 重要不紧急 / 紧急不重要 / 不紧急不重要”，已完成项不进入四象限。
- 四象限任务保留优先级、状态、负责人与日期；点击任务打开现有任务编辑器进入 Review/编辑。

### 4.1.1 移动端参考与落地边界

本迭代以 TickTick iOS 作为移动端布局与信息密度的参考，同时用 Apple HIG 约束控件语义、材质层级和可访问性：

- [Apple HIG — Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)：Tab Bar 位于底部、可用于顶层导航，优先提供清晰标签；搜索可作为尾部 Tab。
- [Apple HIG — Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)：标题、导航控制和操作分组收敛，次要动作进入 More 菜单。
- [Apple HIG — Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables)：分组列表用标题和间距表达层级，文字保持简短并避免关键内容被截断。
- [Apple HIG — Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)：主要操作保持克制的强调色；触控热区至少 44×44pt。
- [Apple HIG — Materials](https://developer.apple.com/design/human-interface-guidelines/materials)：材质用于区分导航/浮层层级，内容层保持足够对比度，避免装饰性毛玻璃。
- [TickTick App Store](https://apps.apple.com/us/app/ticktick-to-do-list-calendar/id626144601)：参考其 iOS 端浮动底部导航、强调色 FAB、白色内容表面、分组列表与 Eisenhower Matrix 的 2×2 结构。
- [TickTick Help — Week View](https://help.ticktick.com/articles/7055782149730861056)、[Month View](https://help.ticktick.com/articles/7055782128335716352)、[List View](https://help.ticktick.com/articles/7055782110086299648)、[Eisenhower Matrix](https://help.ticktick.com/articles/7055782055577124864) 与 [Design Principles](https://help.ticktick.com/articles/7054327235582361600)：确认移动端的多日/周时间轴、月历概览、列表时间块与四象限审查路径。

Demo 只借鉴 TickTick 的布局结构、信息密度与交互路径，不复制其品牌色、插画或专有资源；底部 Tab 补充短标签、保留 44pt 热区和实色内容表面，以符合 Apple HIG 的清晰度与可访问性要求。本 Demo 仍只证明信息架构和交互路径；生产数据模型、持久化、同步、权限和 Local App 行为仍需后续 Decision / Feature / Task / Acceptance。

## 4. 覆盖场景

| 场景 | 可执行交互 | 重点检查 |
| --- | --- | --- |
| Workspace 外壳 | 项目下拉与 Tabs、业务对象切换、侧边栏折叠、顶部形态切换、新建菜单 | 项目身份、团队成员联动、个人入口保持、折叠兜底 |
| 人员排期 | 负荷矩阵、时间轴、周期导航、成员过滤、待排池拖拽 | 自然日期、人员联动、排期与工单共享字段 |
| 个人时间块 | 项目切换、日 / 三日 / 周 / 月 / 列表粒度、空白小时创建、时间块拖拽、Popover / Bottom Sheet 表单、矩阵提示浮层、统计模块、iPhone TickTick 式顶部栏 / 日期条 / 时间轴 / 月历 / 分组列表 / 四 Tab Bar / FAB | 默认置顶、个人上下文保持、团队隔离、类型/紧急度双语义、时间块移动与防重叠、表单字段完整性、统计不挤占画布、iPhone 工作区最大化、滑动与子区域滚动不冲突 |
| 需求工单 | 列表 / 看板 / 日历 / 四象限 Review、搜索筛选、打开任务、iPhone 2×2 四象限与底部视图 Tab | 同一数据多视角、重要/紧急分组、已完成排除、项目隔离、空结果恢复 |
| 双向联动 | 工单编辑起止日期或拖拽排期 | 负责人/日期同步、单一事实源、恢复路径 |
| 任务编辑 | 新建、编辑、保存、取消、模拟冲突 | 草稿保护、冲突恢复、离线禁用 |
| Source Reader | 查看 GitHub 原文、Kshift 上下文、模拟过期和刷新 | 来源分区、新鲜度、只读边界 |
| 统一交付工作流 | Preview、确认、未知结果、查询原回执 | 单一命令身份、不重复写回、恢复路径 |
| 统一工单流水线 | Discussion/Issue/PR 定位、节点切换、待办清单、字段矩阵、流水线编排 | 同一状态机、节点状态、字段自动判断、整体流水线模板 |
| 验收清单 | 标记通过/问题/阻塞、填写备注、导出 | 本地持久化、证据边界、可复核输出 |

## 4.1 统一工单流水线状态机

`?overlay=pipeline` 打开 Discussion、Issue 和 PR 共用的工单流水线管理界面。

- 顶部固定流水线展示完整阶段节点，并区分已完成、当前、等待和阻塞。
- Discussion #321、Issue #323、PR #325 三个入口打开同一流水线，并分别定位到需求补充、Issue 工单、PR 验收节点。
- 每个节点包含自己的待办清单、字段数据矩阵和时间线。
- 字段数据矩阵显示判断要求、数据来源、实际值、自动状态和证据/下一步。
- 状态支持 `PASS`、`FAIL`、`UNKNOWN`、`STALE`、`WAITING`。
- 右侧显示当前等待任务、负责人、轮次、节点汇总和下一步条件。
- 数据源快照支持现状、补齐后和证据过期三种情况。
- “编排流水线”支持新增节点、上移/下移、必选切换、移除、保存草稿和发布模板。

## 5. 建议验收流程

1. 从目标 Issue 复制 Demo URL，并把 `platform`、`theme`、`view` 或 `overlay` 固定到待验收状态。
2. 执行改动涉及的主流程，再执行取消、返回、失败和恢复路径。
3. 切换 macOS、iPhone 和 Windows，确认信息层级与操作结果一致。
4. 至少检查亮色、深色和大字号；涉及动效时再检查减少动态。
5. 检查外围 `lab-header + scenario-strip` 不超过 90px、控件为紧凑高度、场景入口不换行，并确认 `device-frame` 吃掉可用画布。
6. 切换侧栏项目下拉，确认团队人员、人员排期、需求工单和项目 Tabs 同步变化，个人时间块保持不变。
7. 在 iPhone 视图中确认顶部为 Liquid Glass 圆形菜单按钮、月份/年份双层级标题与右侧当前视图胶囊（显示当前 `日 / 三日 / 周 / 月 / 列表` 短标签）；日期条直接贴在顶栏下。点击当前视图胶囊验证单一菜单同时提供上一个 / 今天 / 下一个时间范围与五视图选项，切换后入口短标签和选中项同步。
8. 确认顶部下方的一周辅助条同时显示周数、星期缩写、公历日号和农历日期；点击日期后时间轴与选中状态同步。
9. 确认 iPhone 底部为四项顶层 Tab Bar（日程 / 统计 / 四象限 / 搜索）与独立创建圆钮；打开搜索并过滤结果，点击创建圆钮打开 bottom sheet。
10. 确认主工作区没有整行项目 Tabs、第二行工具栏或全宽 Tab 条；点击、左右滑动和方向键仍可切换页面。
11. 点击底部“日程 / 统计 / 四象限 / 搜索” Tab，确认顶层页面切换与选中态同步；在个人计划内使用左右滑动 / 方向键切换“日程 / 统计 / 详情”时，确认当前时间块粒度不会被重置、每页独立滚动且没有横向溢出。
12. 在周视图中水平拖动时间轴，确认时间轴自身滚动而不误切 Tab；从卡片标题区域左右滑动时仍可切 Tab。
13. 在 macOS 中确认侧边栏贯穿窗口全高，traffic lights、折叠按钮和项目 Tabs 位于同一基线；展开/收起时折叠按钮位置不跳动。检查“固定导航 / 收藏”分区，以及所有条目的图标、标签、左内边距和选中胶囊状态。
14. 在 macOS 个人计划中确认只存在一条内容工具栏：矩阵与日 / 周 / 月在左，时间导航、刷新、设置和新建在右；所有控件中心线一致，没有第二行空白工具条。
15. 收起侧边栏，使用顶部业务对象下拉切换人员排期和需求工单；确认两个对象的展示形态按规则变化。
16. 点击当前项目团队成员，确认主画布过滤且可从工具栏清除。
17. 在待排池拖动一条事项到人员/日期，再切回需求工单确认起止日期已同步。
18. 用键盘走主要路径，确认焦点可见且没有不可达操作。
19. 在验收清单中逐项选择“通过 / 问题 / 阻塞”，记录证据路径或阻断原因。
16. 导出 JSON，附到 PR 的 `## 验收证据`，并在 Acceptance Issue 汇总真实 App、真机和测试证据。

## 6. 改动前后都要做什么

新增或改变交互时：

- 先在 Discussion #321 记录位置、主任务、状态和影响。
- 用 Demo 演示新增路径及其与现有布局的关系。
- 明确加载、空、正常、保存中、成功、失败、冲突、离线、过期和无权限状态。
- 记录取消、返回、重试和未知结果恢复。
- 对 macOS、iOS 和 Windows 标注一致项与允许差异。
- 更新验收清单，不把未运行的真机项写成通过。
- 进入实现后，在 PR 中附 Local App Before/After 和实际测试证据。

## 7. 维护边界

- Demo 使用 fixture，不接入生产服务、GitHub 或数据库。
- Demo 修改必须保持无外部网络依赖。
- 当 KS-UI 的布局层级、导航、跨平台差异或交互状态发生变化时，同步更新 Demo。
- 纯内部实现、性能修复或不影响可观察交互的改动，可不更新 Demo，但 PR 必须写明原因。
- 长期产品截图、真机验收和发布证据继续进入对应 `docs/evidence/` 目录，不放进 HTML fixture。

## 8. 检查命令

```bash
python3 - <<'PY'
from html.parser import HTMLParser
from pathlib import Path
HTMLParser().feed(Path("docs/design/kshift-interaction-demo.html").read_text())
print("html_parse=PASS")
PY
```

浏览器 smoke 检查至少覆盖：视图切换、任务保存、空结果恢复、Source 过期、Workflow 未知结果恢复、离线禁用和验收记录刷新持久化。

## 9. 首页三栏文件工作台 HTML Demo

### 9.1 定位与入口

`docs/design/kshift-home-workspace-demo.html` 是 Feature #498 / Task #502 首页信息架构的独立评审夹具。它只定义**骨架、布局分区、组件插槽、粗粒度状态与最小评审链路**，不提前锁死生产视觉细节、组件库样式、图标库、动效曲线或真实业务逻辑。

本地入口：

```text
http://127.0.0.1:8766/docs/design/kshift-home-workspace-demo.html
```

GitHub Pages 入口：

```text
https://nea541.github.io/Kshift/kshift-home-workspace-demo.html
```

主 Demo 的场景快捷入口也提供「首页 · 三栏笔记工作台」链接。

### 9.2 Slot Manifest

| slot | 所属布局区域 | 可折叠 / 可隐藏 | 最小 / 最大尺寸约束 | data-component |
| --- | --- | --- | --- | --- |
| `workspace-shell` | 整个首页窗口 | 否 / 否 | 桌面最小 960×600；中屏最小 720×600；紧凑最小 320×600 | `KshiftHomeWorkspaceShell` |
| `primary-sidebar` | 左栏整体（Workspace Switcher + 智能分组 + 本地文件树 + Todo 状态栏） | 桌面 / 中屏固定；紧凑为可开关抽屉 | 244–320px；紧凑抽屉最大 86vw / 310px | `KshiftWorkspaceSidebar` |
| `workspace-switcher` | 左栏顶部 | 否 / 否 | 顶栏 38–44pt 高；不改变侧栏宽度 | `WorkspaceSwitcher` |
| `smart-navigation` | 左栏上半 | 否 / 可隐藏 | 侧栏 244–320px | `SmartNavigation` |
| `local-file-tree` | 左栏中部 | 目录可折叠 / 否 | 侧栏 244–320px；纵向滚动 | `LocalFileTree` |
| `todo-status-bar` | 左栏底部 | 否 / 否 | 固定在侧栏底部；最小 120px 高 | `TodoStatusBar` |
| `todo-list-pane` | 中栏 | 否 / 在预览覆盖时可隐藏 | 最小 360px（桌面）/ 主区全宽（中屏、紧凑） | `TodoTimelineList` |
| `file-metadata` | 右栏顶部 | 否 / 否 | 单行或换行 chip；不得截断关键日期 | `DocumentMetadata` |
| `markdown-preview-pane` | 右栏 | 否 / 中屏、紧凑可与列表切换 | 最小 360px（桌面）/ 主区全宽（中屏、紧凑） | `MarkdownPreview` |
| `markdown-preview-view` | 右栏正文 | 否 / 编辑时可隐藏 | 可滚动；正文最大阅读宽度约 720px | `MarkdownRenderer` |
| `markdown-source-editor` | 右栏正文 | 否 / 预览时可隐藏 | 与预览区相同视口；文本域可滚动 | `MarkdownSourceEditor` |
| `quick-capture-dialog` | 全局模态 | 否 / 可取消 | 320–520px 宽；内容区可滚动 | `QuickCaptureDialog` |

### 9.3 组件映射

| data-component | 目标实现职责 | 对应后续实现 |
| --- | --- | --- |
| `KshiftHomeWorkspaceShell` | 三栏壳层、响应式栅格与 Workspace 上下文 | #502 |
| `SmartNavigation` | 收件箱 / 今日 / 最近 7 / 30 天智能分组与当前范围高亮 | #502 |
| `LocalFileTree` | 个人本地 Kshift 文件夹 / 文件目录树、展开折叠与文件夹过滤 | #502 + #503 |
| `TodoStatusBar` | Todo 计数、完成进度、逾期计数与状态过滤 | #502 |
| `TodoTimelineList` | 按时间分组展示 Todo、完成切换、选择与预览联动 | #502 |
| `MarkdownPreview` / `MarkdownRenderer` | 文件元数据、Markdown 预览与编辑切换 | #502 |
| `QuickCaptureDialog` | 最小快速捕获流程，创建 Task / Note 文件 fixture | #502 |
| `MarkdownSourceEditor` | Markdown 源码编辑占位；生产复用现有 Live Preview 编辑器 | #502 |

### 9.4 状态矩阵

| 状态 | Demo 入口 | 验收边界 |
| --- | --- | --- |
| Normal | 默认打开 `今日` | 三栏均有内容；左栏智能分组、文件树与 Todo 状态栏可见；中栏按时间分组；右栏展示当前文件 Markdown |
| Empty | 顶部「空态」按钮 | 中栏显示可恢复空态；右栏不残留旧文件；关闭空态恢复选择 |
| Filtered | 搜索框或 Todo 状态过滤 | 计数、列表与空态一致；过滤只影响当前范围 |
| Selected | 点击中栏 Todo 或文件树文件 | 中栏选中态、文件树当前项与右栏预览保持一致 |
| Editing | 右栏「编辑」 | 保留草稿，切回预览后渲染当前 Markdown；不写生产服务 |
| Quick Capture | 中栏「新建」或 `⌘N` / `Ctrl+N` | 创建 Task / Note fixture，选择新文件并进入对应分组 / 预览 |
| Responsive | 顶部「桌面 / 中屏 / 紧凑」 | 三栏 → 两栏 → 抽屉单列；中屏 / 紧凑通过列表 / 预览切换工作 |
| Theme | 顶部「Dark / Light」 | 所有区域使用语义表面与文本变量；无对比度丢失或硬编码白底 |

### 9.5 响应式声明

- `desktop`：三栏网格 `244–320px / minmax(360px,1fr) / minmax(360px,1.08fr)`；保持所有三栏同时可见。
- `medium`：两栏网格 `244px / 1fr`；中栏与右栏共享主区，通过「预览」与「返回列表」切换；保留左栏全部内容。
- `compact`：单栏 + 左栏抽屉；默认展示列表，点击 Todo / 文件后进入预览，`返回列表` 回到清单；侧栏打开时显示 scrim，Escape 关闭。
- 所有断点必须保持 32pt 以上鼠标目标、44pt 以上触控目标、无文档级横向溢出、无标签竖排或元数据截断。

### 9.6 最小评审走查

1. 打开首页 Demo，确认默认 `今日` 范围：左栏显示智能分组、个人本地文件树、Todo 状态栏；中栏按 `已逾期 / 今天 / 明天 / 之后 / 无日期 / 已完成` 分组；右栏显示 Markdown 预览。
2. 切换 `收件箱`、`最近 7 天`、`最近 30 天`，确认列表和计数同步变化；点击左侧文件树文件夹与文件，确认文件夹过滤和预览切换。
3. 点击 Todo 的完成圆圈，确认状态栏的待办 / 完成 / 逾期计数与进度同步刷新；点击 Todo 行，确认右侧预览与选中态更新。
4. 在右栏点击「编辑」，修改 Markdown 后切回预览，确认标题、todo、有序列表、引用、代码和链接按语法显示。
5. 按 `⌘N` / `Ctrl+N` 打开快速捕获，分别创建 Todo 和 Note 文件，确认文件树、中栏（Todo）与右栏预览更新；Note 仅出现在文件树，不混入 Todo。
6. 切换 `中屏` / `紧凑`：确认中栏与右栏通过「预览 / 返回列表」切换；紧凑模式打开左侧抽屉、关闭抽屉；确认无横向截断。
7. 打开 `Dark`，确认所有区域使用语义变量；打开 `插槽轮廓` 核对 `data-slot`、`data-component` 和 `id` 契约；点击 `空态` 确认空态可恢复。
