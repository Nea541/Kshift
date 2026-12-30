---
slug: /evidence/issue-656-mobile-hig
title: Kshift 移动界面改造与验证
type: evidence
status: review
updated: "2026-12-30"
owner: "@Nea541"
keywords:
  - iOS
  - Apple HIG
  - Dynamic Type
  - macOS
description: 用项目首页、四个工作页面和编辑器的模拟器截图记录移动端重构，并列出实测边界。
---

# Kshift 移动界面改造与验证

[任务 #656](https://github.com/Nea541/Kshift/issues/656) · [界面规范](../../specs/ui.md) · [操作说明](../../release-notes/2026-12-29-mobile-hig.md)

iPhone 和 Mac 窄窗共享待办、日历、看板和排期四个入口。看板的「＋」在右下角，其他页面在右上角。编辑任务时，标题、描述和常用工具紧贴键盘，原页面保持可见。

## 优先级标题

移动看板标题改为「优先级」。四格直接使用任务已有的 P0、P1、P2、P3 代号，保留各自的文字说明与颜色。底栏仍为「看板」。以下均为隔离演示项目，前后采用相同屏幕尺寸。

| 设备 | 调整前 | 调整后 |
| --- | --- | --- |
| Mac 360 × 738pt，Roadmap | ![原来的罗马数字](quadrants/roadmap.png) | ![P2 下的两条原任务](priority/roadmap.png) |
| Mac 402 × 710pt，Launch Room | ![原四象限](quadrants/mac.png) | ![四个优先级代号](priority/mac.png) |
| iPhone 17e 模拟器 | ![原数字图标](quadrants/iphone.png) | ![优先级看板](priority/iphone.png) |

- [360pt 演示项目](priority/compact.png)与 402pt 实窗内四格从左到右、从上到下依次为 P0、P1、P2、P3。标题按钮高度均为 44pt，辅助功能名称包含代号与说明，任务数单独朗读。
- 点 P1 可打开[单格列表](priority/filtered.png)。[iPhone 列表](priority/iphone-list.png)保留相同的代号与说明。返回按钮的辅助功能名称为「返回优先级」。完成、恢复、编辑、在空格新建和状态筛选沿用原行为。
- [360pt](priority/mac-360.json) 与 [402pt](priority/mac-402.json) 各检查七个状态，均为单窗口，控件无横向越界。每个尺寸另有五次辅助功能检查，问题数为零。
- iPhone 17e 模拟器通过优先级交互与[深色辅助字号](priority/large.png)两项测试。四格标题均可完整显示，较长的任务名仍会在两行后截断。
- Swift 测试通过 463 项，按环境跳过 14 项。macOS 与 iOS 模拟器 Debug 构建、CLI 合同、R0、能力目录、平台边界、反向覆盖和关系审计通过。构建路径检查仍报告主线已有的四条历史命令未指定构建路径。实体 iPhone 尚未验证。

## 四象限任务视图

此节保留 657.5 的历史样式。当前标题与代号见上方「优先级标题」。

用户提供的参考图把任务直接放在四格里。657.5 以这张图为准，取代下文两轮「摘要格加下方列表」的交互。保留 Kshift 原有的四个底栏入口。

| 窗口与演示项目 | 调整前 | 调整后 |
| --- | --- | --- |
| Mac 360pt 宽，Roadmap（原高 710pt，现高 738pt） | ![原先两条任务排在摘要格下方](viewport/team-overview.png) | ![两条 P2 任务在左下格](quadrants/roadmap.png) |
| Mac 402 × 710pt，Launch Room | ![旧版十字分隔筛选器](viewport/after-board.png) | ![六条任务分别显示在所属的格子中](quadrants/mac.png) |
| iPhone 17e 模拟器，Launch Room | ![旧版 iPhone 看板](viewport/iphone-board.png) | ![iPhone 四象限与右下角新建入口](quadrants/iphone.png) |

- Ⅰ 重要且紧急、Ⅱ 重要不紧急、Ⅲ 不重要但紧急、Ⅳ 不重要不紧急依次显示 P0、P1、P2、P3 任务。沿用原优先级，截止日期只影响日期标注。四格各自滚动，标题固定。右下格在可滚动区域外预留加号空间。
- 点方框完成或恢复任务。点任务名打开编辑器。在 [完成后的第 Ⅱ 格](quadrants/checked.png) 中，Ship brief 移到 Review window 后面，文字变灰。恢复后回到原始排序。点「没有任务」可在对应优先级新建。[只读项目](quadrants/readonly.png)隐藏加号，不能改动任务。
- 点标题展开[本格任务](quadrants/high.png)，还能[按状态筛选](quadrants/filtered.png)。从[更多操作](quadrants/menu.png)打开全部任务、搜索或切换项目。点返回回到四象限。
- [360pt](quadrants/mac-360.json)、[402pt](quadrants/mac-402.json) 以及 [360pt Release](quadrants/release-360.json) 各记录初始、完成、恢复、展开、返回、打开和关闭菜单七个状态。每组有五次辅助功能检查，均未发现重复或缺失标识。没有附加窗口、外置面板或横向越界。360pt 窗口每格 159 × 280pt，间距 10pt，方框热区 44 × 44pt。
- macOS arm64 本地 0.8.0（657.5）使用应用提交 ad4c1738。签名和安装文件比对通过。安装后回到 360 × 738pt 的 Roadmap，四个标题和两条任务均可访问。截图和交互测试使用隔离演示数据。
- iPhone 17e 模拟器浅色两项、深色三项 UI 测试通过。[深色模式](quadrants/dark.png)和[辅助字号](quadrants/large.png)均显示四个象限。辅助字号下长标题可能在两行后截断，点标题可查看全文。[当前优先级没有匹配](quadrants/search.png)时可以保留关键词、放宽范围，也可以清空搜索回到[完整列表](quadrants/list.png)。
- Swift 测试通过 463 项，另有 14 项跳过。CLI 合同、R0、能力目录、平台边界、反向覆盖和关联审计通过。构建治理检查仍报告基线的四条旧命令缺少构建路径参数。未在实体 iPhone 上验收。

## 窗口内操作与看板十字格

### 桌面移动模式的窗口边界

在 402 × 710pt 的同一窗口打开设置。旧版单独创建的面板宽 470pt，起点为 x = −34pt，「完成」按钮最右侧在 x = 420pt。新版面板在应用内容区内从 x = 0 开始，「完成」按钮最右侧在 x = 386pt，保留 16pt 边距。

| 设置 | 调整前 | 调整后 |
| --- | --- | --- |
| 402pt 个人空间 | ![原设置超出应用窗口](viewport/before-settings.png) | ![新版设置位于窗口内](viewport/after-settings.png) |

360pt 宽的 [Launch Team 设置](viewport/team-settings.png)和[工作区管理](viewport/team-management.png)沿用同一窗口。点击右上角的「完成」回到上一层。

- [原设置窗口记录](viewport/before-402.json)与 [360pt](viewport/after-360.json)、[402pt](viewport/after-402.json) 实测记录分别来自隔离的 macOS Demo 进程。新版分别检查了看板、工作区选择、设置、外观、返回、管理、编辑、取消、退出管理和关闭设置。每一步只显示一个应用窗口，没有外置 AXSheet 或横向越界的具名操作控件。长列表中可滚动到的项目单独记录。
- 「返回」回到上一级，「完成」关闭当前页面。打开[外观](viewport/appearance.png)、[工作区编辑](viewport/edit.png)、[权限](viewport/team-permissions.png)或[筛选](viewport/team-filter.png)时，底下的页面不会抢占操作。产品内选择器和确认框受当前视口约束。系统授权、输入法、外部应用及操作系统窗口装饰仍由各平台提供。
- [编辑器检查记录](viewport/editor-steps.json)覆盖 33 个检查点。在 402 × 710pt 窗口依次测试[日程菜单](viewport/editor-schedule.png)、[日期](viewport/editor-date.png)、[完整编辑](viewport/editor-expanded.png)、[历史](viewport/editor-history.png)和[新建标签](viewport/tag.png)。取消选日、关闭历史、确认继续编辑后，当前草稿仍可操作。测试使用独立演示数据，未写入用户项目。
- 360 × 480pt 的自动回归用例检查首层面板的实际尺寸、没有附加子窗口，以及从一层切换到另一层再关闭时，底层交互状态是否恢复。iPhone 模拟器保留[系统设置弹层](viewport/iphone-settings.png)、[日程日期选择](viewport/iphone-date.png)和[月视图](viewport/iphone-calendar.png)。实机键盘、VoiceOver 和系统手势仍需人工确认。

### 优先级十字格（657.4 历史记录）

| 原来的四个卡片 | 657.4 十字格 | 按状态和优先级筛选 |
| --- | --- | --- |
| ![旧版看板](viewport/before-board.png) | ![十字分隔线](viewport/after-board.png) | ![选择进行中和 P1](viewport/board-selected.png) |

四个区域共用一个表面和十字分隔线。点一格筛选，再点恢复。下方列表、[任务状态菜单](viewport/board-status.png)和新建预填保持原有功能。[Roadmap](viewport/team-overview.png)和 [iPhone](viewport/iphone-board.png) 使用同一排布。[四个按钮的几何数据](viewport/board-checks.json)验证各边在中心相交、没有间隙。以下保留前序版本记录。

本轮还检查了[深色设置](viewport/dark-settings.png)、[深色十字格](viewport/dark-board.png)、[辅助字号](viewport/large-board.png)和 [360pt Release 实窗](viewport/release-360.json)。iOS 快速编辑选择日期第一次自动点击时系统菜单尚在移动，未打开日期页。重新运行浅色和深色测试均通过。上述证据为本地测试，尚未完成实体 iPhone 的人工验收。

## 移动看板四象限

以下为 657.3 的历史记录。该版移动看板先展示 P0 紧急、P1 高、P2 中、P3 低四个优先级，再列出匹配的任务。每格显示数量，常规字号下还预览按当前排序排在第一的任务。原来的状态选择器移到任务列表标题右侧。两部分一起滚动。

| 402pt 改造前 | 402pt 改造后 | 点 P1 高 |
| --- | --- | --- |
| ![原状态筛选](board/mac-before.png) | ![四象限和全部任务](board/mac-overview.png) | ![只看 P1](board/mac-high.png) |

- 同一份 Launch Room 演示数据有六条任务。旧版首次显示两条待处理任务。新版默认跨状态显示全部六条，包括一条已完成任务。P0 至 P3 分别有 1、2、3、0 项。点 P1 后下方只显示 Ship brief 和 Review window，再点一次恢复原列表与顺序。[iPhone 高优先级示例](board/iphone-high.png)使用同一组数据。
- 在 402 × 710pt 的 Mac 窄窗中，通过外部辅助功能接口读取按钮和任务行。[位置与数量](board/mac-metrics.json)、[原版检查](board/mac-before-ax.json)、[总览](board/mac-overview-ax.json)、[选中](board/mac-high-ax.json)和[恢复](board/mac-restored-ax.json)均来自独立 Demo 窗口。
- 使用和用户截图相同的 [Roadmap 项目](board/roadmap.png)复查 360 × 738pt 窗口。两条任务都属于 P2，可以看到待处理和进行中的任务。选中[空象限](board/roadmap-empty.png)后可以恢复全部。
- 在 [Mac 只读项目](board/viewer.png)和 [iPhone 只读项目](board/iphone-viewer.png)中仍可点选象限，检查没有新建、改状态或任务操作菜单。[只读审计](board/viewer-ax.json)同时核对了只读提示，原先重复的锁图标和文字已合为单个辅助功能元素。
- 在 iPhone 17e 模拟器上检查[四象限](board/iphone-overview.png)、[组合筛选](board/iphone-filtered.png)和[空象限](board/iphone-empty.png)。选择 P1 和「进行中」后点加号，确认新任务沿用这两个选项，随后取消。已完成状态下新建仍默认待处理。
- 先选 P1 再搜索 VoiceOver，P2 显示一条任务。点[查看全部](board/search-recovery.png)后[保留关键词并显示该任务](board/search-results.png)。排序和全局筛选仍由共享任务列表提供。
- [深色总览](board/dark.png)和[组合筛选](board/dark-filtered.png)使用同一套优先级和选中标记。[辅助功能 XL](board/large.png)下优先级名称移到第二行，隐藏标题预览，列表仍可向上滚动。
- 单元测试覆盖四档顺序、按状态计数、空结果、同一优先级重复点击、共享搜索、项目切换和新增草稿的默认值。常规桌面看板继续按状态分列。

## 移动日历空间复验

对 [#657](https://github.com/Nea541/Kshift/pull/657) 的验收反馈是模式选择占了一整行，日视图又重复显示日期。修复后，点日期栏最右边的当前模式名称可选择日、三日、周、月、年和列表。日视图把时区放在「全天」下方。空的全天区域仍然支持双击新建。

| 原界面 | 收起菜单 | 展开菜单 |
| --- | --- | --- |
| ![原日视图](compact/day-before.png) | ![单行日期工具](compact/day-after.png) | ![六种视图的原生菜单](compact/menu.png) |

对照使用同一台 Mac 的 402 × 710pt 窗口、同一组 Launch Room 演示任务和项目时间 2026 年 12 月 24 日 08:00。高度取自外部辅助功能树中的 calendar-timeline-scroll。以下差值只针对该窗口和空全天栏，字号或当天内容变化会影响实际高度。

| 项目 | [修复前](compact/metrics-before.json) | [修复后](compact/metrics-after.json) |
| --- | ---: | ---: |
| 日期与视图控件区域 | 92pt | 48pt |
| 时间轴起点距窗口顶部 | 306pt | 189pt |
| 时间轴可见高度 | 340pt | 457pt |
| 完整可见的整点标签 | 07:00 至 13:00 | 07:00 至 15:00 |

时间轴多出 117pt。单行切换省出 44pt，移除重复日期及分隔线省出 59pt，空全天区域由 58pt 减至 44pt。保留原来的小时高度。日期、上一周期、今天、下一周期与视图菜单在同一行，日模式按钮为 44 × 44pt。[原界面审计](compact/ax-before.json)和[新版审计](compact/ax-after.json)均无重复标识或缺失控件。首次测试发现菜单文字和图标各占一个辅助功能按钮，合并为单个元素后重新通过。

- 独立 Mac 演示窗口实测依次从日切换至年、月、列表、周、三日再回到日，当前日期仍为 12 月 24 日，每次展开时勾选标记均与当前视图一致。
- iPhone 17e 模拟器验证菜单切换、选中日保留、周视图进入日视图再返回。常规字号不额外显示大标题。[日](compact/iphone-day.png)、[三日](compact/iphone-three.png)、[周](compact/iphone-week.png)、[月](compact/iphone-month.png)、[年](compact/iphone-year.png)和[列表](compact/iphone-list.png)保留同一行入口。
- 本地 657.2 验收构建取自 fa3e9d2a。[Release 实测高度](compact/metrics-release.json)同样为 457pt，[Release AX 检查](compact/ax-release.json)通过。
- 复测使用演示数据，不代表用户已完成终态验收。下方各节保留之前迭代的证据。

## 日历视图切换

以下是 #657 的首次验收记录，新版以[移动日历空间复验](#移动日历空间复验)为准。初版的日、三日、周、月、年五个时间尺度可以直接选择。日期栏右侧的列表图标保留原有连续 14 天的任务列表。横屏高度较小或使用辅助功能大字号时，在日期栏右侧打开当前视图菜单。首次进入仍默认选中周。

| 之前的入口 | 本轮周视图 | 本轮年视图 |
| --- | --- | --- |
| ![原日期栏和图标菜单](after/calendar.png) | ![周视图与五档切换](calendar/week.png) | ![十二个月份](calendar/year.png) |

| 日 | 三日 | 月 |
| --- | --- | --- |
| ![日视图](calendar/day.png) | ![三日视图](calendar/three.png) | ![月视图](calendar/month.png) |

### 验证路径

- 在 iPhone 17e 模拟器上运行 testCalendarScalePickerAndYearNavigation。逐个点击五档，验证切换前后选中日期相同。日、三日、周分别检查 1、3、7 个日期标题。常规字号时，七个日期在同一屏，日期和分段按钮的目标宽度均至少 44pt。
- 从 2026 年切至 [2027 年](calendar/nextyear.png)，验证一月标签与日期一起更新。上一年、下一年和今天使用项目时区。选中 12 月 30 日再点二月，落在 [2 月 28 日](calendar/february.png)。从 [14 天列表](calendar/list.png)打开菜单可以回到年视图。
- testCalendarScaleMenuAtLargeText 从[大字号菜单](calendar/large-menu.png)进入[月份列表](calendar/large-year.png)，再点一个可见月份打开月视图。每月是一个可点击的整体，辅助功能说明包含年月和有任务的天数。预览中高亮有匹配任务的日期。
- testWeekHeaderOpensSelectedDay 验证在周视图点击第一天后，日视图只显示所选日期。深色模式 4 项用例通过，含五档切换、大字号菜单、月历与排期、从周进入日。深色示例包括[日](calendar/dark-day.png)、[三日](calendar/dark-three.png)、[周](calendar/dark-week.png)、[月](calendar/dark-month.png)、[年](calendar/dark-year.png)和[列表](calendar/dark-list.png)。
- 模型测试覆盖闰日、首日偏好、项目时区、跨年自然日跨度、午夜结束与次日续段、筛选后的可见任务数、旧列表偏好和不同工作区、项目及标签页的视图恢复。
- Mac 开发版实测从 402pt 的[年视图](calendar/ax-year.json)点击二月进入[月视图](calendar/ax-month.json)，调整至 [1142pt](calendar/ax-regular-1142.json) 后仍选中 2026 年 2 月 28 日。三份外部 AX 审计均无缺失、重复标识或其他问题。窗口渲染检查包含[标准宽度](calendar/mac-light.png)、[窄窗深色](calendar/mac-compact-dark.png)和[辅助功能字号](calendar/mac-compact-accessibility3.png)。

本轮日历实现提交为 59ba18d6。上述证据使用本地 Demo 数据。日期语言受设备与应用偏好影响，截图中的月份名称有英文显示。尚未进行真机和人工 VoiceOver 验收。

## 全页面交互复查

本轮在 #657 上继续迭代，代码提交为 af81f0b9。下面左列使用本 PR 前几轮的模拟器存档，右列为本轮复测。比较相同操作入口与结果，设备、测试数据和日期可能不同。

| 操作 | 之前 | 本轮 |
| --- | --- | --- |
| 浏览项目 | ![原项目列表](after/launcher.png) | ![项目与创建入口](interactions/projects.png) |
| 折叠今日任务 | ![原待办](after/todos.png) | ![折叠分组](interactions/collapsed.png) |
| 无结果时清空关键词 | ![原搜索](after/search.png) | ![整行搜索和清除按钮](interactions/empty.png) |
| 查找其他状态的任务 | ![原看板](after/board.png) | ![直接前往有结果的状态](interactions/boardmatch.png) |
| 选择当日任务 | ![原日历入口](after/calendar.png) | ![完整月历与当日列表](interactions/calendar.png) |
| 按人和日期看排期 | ![原排期](after/schedule.png) | ![只看选中日期和返回整周](interactions/focusday.png) |
| 移动任务日期 | ![原快速输入](keyboard/titletools.png) | ![任意日期选择器](interactions/datechoice.png) |
| 按类别清空筛选 | ![原筛选](utilities/after/filters.png) | ![清除状态筛选](interactions/filters.png) |

### 操作检查

- 个人空间从[首次设置](interactions/welcome.png)进入项目列表，再到[创建项目](interactions/createproject.png)。按 Shanghai [搜索时区](interactions/zones.png)并返回。GitHub 导入从[仓库列表](interactions/repos.png)到[确认导入目标](interactions/importproject.png)后更换仓库。使用 Demo，未申请真实授权或发起实际导入。
- 先折叠再展开[待办](interactions/daily.png)，[左滑](interactions/swipe.png)后点删除并取消，检查任务仍可用。清空搜索，输入 VoiceOver 后跳到[受阻](interactions/statusboard.png)，确认原任务可见。只读用户[可查看任务](interactions/viewer.png)，新建入口隐藏。模型测试同时覆盖跨项目草稿拒绝写入。
- 在[月历](interactions/month.png)检查 35 或 42 个日期，首尾按钮都能轻点，再进入[当天时间轴](interactions/oneday.png)。排期选中某天后再点「显示整周」。模型测试覆盖跨年周界、跨日未逾期、夏令时前后移期和跨午夜标记与日程的一致性。
- 在键盘日程菜单中打开日期面板并取消。展开完整详情后[收回快速编辑](interactions/backtodraft.png)，检查原始标题仍在。另测保存后重开任务。
- 通过[设置首页](interactions/settings.png)进入管理页，检查完成和返回，再打开[操作指南](interactions/guide.png)和新建团队页面。筛选验证单类清除和全局重置两条路径。
- iPhone 17e 深色模拟器复查[月历](interactions/dark-calendar.png)和[排期](interactions/dark-focusday.png)，辅助功能 XL 字号复查[键盘](interactions/dark-ax-titletools.png)、[待办](interactions/dark-ax-todos.png)、[看板](interactions/dark-ax-board.png)、[日历](interactions/dark-ax-calendar.png)、[人员排期](interactions/dark-ax-schedule.png)。待办的 XCUITest 审计覆盖元素描述、文字裁切、元素识别与对比度。

### 环境及边界

本轮在 iOS 27.0 的 iPhone 17e 和 iPhone 18 Pro 模拟器上分组执行 MobileNavigationTests。17e 深色 5 项、18 Pro 浅色 4 项均通过，另用 17e 验证只读项目。最后一次调整日期显示与错误页后，17e 再次通过日历与排期、筛选与设置两项。曾有两次测试同时使用同一模拟器导致测试进程中断，分开运行后重新核对每个用例的结果。日期格式跟随系统或应用语言，部分截图为英文日期。未使用真实账号，也未连接实体 iPhone。

Mac 402pt 窄窗的四个主页面及工作区选择、个人空间、团队、编辑、设置、外观和新建团队共 11 页复查，均为 0 个问题、0 个缺失标识和 0 个重复标识。报告在 [主页面](ax/) 和 [工作区与设置](utilities/ax/)。

## 工作区与辅助页面

本轮对比以 f0893822 为基线，使用同一份 Demo 快照和 402×874pt 的 Mac 窄窗。旧版把保存、撤销和每行的移除按钮一直摆在首屏。新版把名称、颜色和当前身份放到一起，轻点「编辑」才进入修改。唯一所有者显示锁定图标，其他成员的角色变更和移除集中在成员菜单。

| 管理团队 | 改造前 | 改造后 |
| --- | --- | --- |
| Mac 窄窗 | ![原管理页](utilities/before/mac-team.png) | ![新管理页](utilities/after/mac-team.png) |
| iPhone | ![原管理页](utilities/before/management.png) | ![新管理页](utilities/after/management.png) |
| 设置 | ![原设置](utilities/before/settings.png) | ![新设置](utilities/after/settings.png) |
| 筛选 | ![原筛选](utilities/before/filters.png) | ![新筛选](utilities/after/filters.png) |

iPhone 的团队示例使用了一个没有显示名称的测试账号，验证本人显示为「我」以及唯一所有者保护。两组截图的成员顺序因此不同。浅色截图来自 iPhone 17e 模拟器，深色与大字号补充材料在下方。

- [工作区与项目](utilities/after/chooser.png)按所属工作区列出项目，创建入口靠近工作区列表。[新建](utilities/after/newspace.png)与[编辑](utilities/after/editspace.png)使用相同的名称和色板控件。
- [成员操作](utilities/after/roles.png)和[移除确认](utilities/after/confirmation.png)分别展示选择与确认。测试选择取消并检查成员仍在。[邀请](utilities/after/invitation.png)保留当前版本已有账号的选择能力，未实现 [#635](https://github.com/Nea541/Kshift/issues/635) 的链接邀请或 Apple 登录。测试仅选择候选人并取消，未发送邀请。
- [个人空间](utilities/after/personal.png)、[团队只读状态](utilities/after/readonly.png)和[权限详情](utilities/after/permissions.png)按实际权限显示不同内容。
- [大字号](utilities/after/ax-management.png)下成员姓名与角色分行显示。[操作指南](utilities/after/guide.png)指向实际可见的移动入口。
- [Mac 深色管理页](utilities/after/mac-team-dark.png)与[设置首页](utilities/after/mac-settings.png)使用同一测试窗口尺寸。

Mac 窄窗实测从选择器打开个人管理页，切换到团队，再进入编辑页。[选择器](utilities/ax/u-chooser.json)、[个人空间](utilities/ax/u-personal.json)、[团队](utilities/ax/u-team.json)、[编辑页](utilities/ax/u-edit.json)、[设置](utilities/ax/u-settings.json)、[外观](utilities/ax/u-appearance.json)和[新建工作区](utilities/ax/u-create.json)均通过外部 AX 检查。

测试分别覆盖更改颜色后取消、重新进入后保存、只读工作区隐藏写入口、取消移除成员、筛选及重置、设置直达管理页、打开指南和取消新建工作区。iPhone 辅助功能字号下运行文字裁切与控件描述检查。Mac 另在 402pt 宽实际窗口中走查菜单、编辑、返回和切换。

iPhone 17e 深色模式复测了[管理页](utilities/after/dark-management.png)、[色板](utilities/after/dark-editspace.png)、[移除确认](utilities/after/dark-confirmation.png)、[设置](utilities/after/dark-settings.png)和[筛选](utilities/after/dark-filters.png)。浅色设置页截图拍摄于设置分类图标恢复为圆形之前，最新图标形状见深色设置页。

## iPhone 17e 模拟器对比

使用 iPhone 17e 模拟器、iOS 27.0、Xcode 27.3 和 Demo 的 Launch Room。改造前构建自 24982027，与 v0.8.0 的应用代码相同。截图来自真实 SwiftUI 界面，日期按运行时的项目时区显示。看板分别展示初始与切换后的状态。两张新建任务截图均为空标题。

| 页面 | Before | After | 观察 |
| --- | --- | --- | --- |
| 项目 | ![旧项目](before/launcher.png) | ![新项目](after/launcher.png) | 去掉重复工作区名与禁用的任务搜索，整行可打开项目 |
| 待办 | ![旧待办](before/todos.png) | ![新待办](after/todos.png) | 分组标题与计数相邻，统一任务行，保留独立的完成按钮 |
| 看板 | ![旧看板](before/board.png) | ![新看板](after/board.png) | 原生分段选择器，切换页面后保留所选状态 |
| 日历 | ![旧日历](before/calendar.png) | ![新日历](after/calendar.png) | 日期范围简写，列和时间轴随文字大小调整 |
| 排期 | ![旧排期](before/schedule.png) | ![新排期](after/schedule.png) | 人员和任务使用分组列表，底栏由系统管理 |
| 新建任务 | ![旧编辑器](before/editor.png) | ![新编辑器](after/editor.png) | 默认高度约 150pt，键盘上方保留列表上下文 |

## 键盘工具栏迭代

上一轮将完整属性表和项目路径放在输入区。此版默认显示底部快速输入面板。顶部不再占用一行导航，标题和描述共用一个背景。输入标题后出现保存箭头，轻点面板外侧可取消。草稿有改动时要求确认放弃。点「…」再点双箭头，可以带着原有内容进入完整详情核对项目、修改日程或查看历史。

| 上一轮 | 空白输入 | 输入标题后 |
| --- | --- | --- |
| ![上一轮](keyboard/previous.png) | ![空白输入](after/editor.png) | ![带保存按钮](keyboard/titletools.png) |

设计参照 Apple [虚拟键盘](https://developer.apple.com/design/human-interface-guidelines/virtual-keyboards)、[工具栏](https://developer.apple.com/design/human-interface-guidelines/toolbars)及[无障碍](https://developer.apple.com/design/human-interface-guidelines/accessibility)指南。

| 输入位置 | 常用 | 更多 |
| --- | --- | --- |
| 标题 | ![标题常用](keyboard/titletools.png) | ![扩展属性](keyboard/moretools.png) |
| 描述 | ![描述常用](keyboard/formattools.png) | ![扩展格式](keyboard/moreformats.png) |

[展开详情](keyboard/expanded.png) · [源码](keyboard/source.png) · [收起键盘后](keyboard/hidden.png) · [辅助功能字号](keyboard/ax-titletools.png)

- testCompactComposerCanExpandWithoutLosingText 检查面板高度与键盘的相对位置、完整属性表默认隐藏、展开详情后的项目归属与标题保留。系统键盘的辅助功能边框可能不含候选词栏。
- testKeyboardToolsKeepDraftAndFollowFocus 检查优先级、四组操作的位置和大小、焦点切换、插入待办、切换源码、收起键盘与保存重开。重开后检查任务优先级和描述的 Markdown 源码。
- [Mac 常用栏](ax/editor-ax.json)和[Mac 扩展栏](ax/editor-more-ax.json)均在 402pt 窗口中由外部 AX 检查。两次检查都没有缺失标识、重复标识或其他报错。
- testLargeTextKeyboardTools 检查大字号标题工具栏，打开扩展工具后收键，重新聚焦应回到常用工具。
- 工具栏测试以系统键盘按键区的上边缘为界，逐个检查按钮能够点击、同一行排列，命中区域不小于 44×44pt，互不重叠且位于屏幕内。

## 验证方法

在独立工作区构建 Debug，使用独立模拟器运行 Kshift-iOS-PlannerTests 和 MobileNavigationTests。测试每次从隔离偏好启动，选择 Launch Room。项目和任务交互使用 Demo，不向正式工作区写入数据。

- [大字号日历](after/ax-calendar.png)、[大字号待办](after/ax-todos.png)、[大字号看板](after/ax-board.png)和[深色大字号排期](after/ax-schedule.png) 使用 Accessibility XL。大字号标题下方显示项目名称，日期操作换行，时间列为小时留出空间。
- [编辑已保存任务](after/detail.png)、[搜索](after/search.png)、[切换工作区](after/context.png) 分别展示写入后重新打开、无结果和切换面板。滑动到[排期末尾](after/end.png)后，测试确认最后一行可点击，且下边缘在系统标签栏上方。
- 深色模式复测了[待办](after/dark-todos.png)、[任务编辑](after/dark-editor.png)和[排期末行](after/dark-end.png)。大字号导航和搜索、编辑、上下文切换两组测试均通过。
- Mac Debug App 经 AX 缩至 402pt，屏幕限制下实测 402×734pt。进入项目并逐一切换四个标签，拉宽后恢复 1180pt。外部 AX 检查结果均为 0 个问题、0 个重复、0 个缺失。详见[待办](ax/todos-ax.json)、[日历](ax/calendar-ax.json)、[看板](ax/board-ax.json)、[排期](ax/schedule-ax.json)。
- 本地 Swift 测试使用仓库 mock_server、TLS fixture 和 WorkspaceLauncherVisualTests 输出目录。初次运行默认远端不可达，改用项目自带测试服务后 RustFFIIntegrationTests 成功读取和更新测试数据。
- scripts/test-cli-contract.sh 对照 CLI 与 MCP，输出 CLI contract checks passed。未更改 catalog 或数据合同。

## 本地结果

| 检查 | 结果 |
| --- | --- |
| make swift-test | XCTest 共 468 项，454 通过、14 跳过、0 失败。Swift Testing 另有 9 项通过。跳过项需要外部服务、其他视觉夹具目录或性能开关。 |
| Kshift-iOS-PlannerTests | 2 项通过。需要真实服务器和多账户的 Live P0 场景跳过。 |
| MobileNavigationTests | iPhone 17e 上分别复测七个场景，包括输入面板尺寸、展开、改动放弃确认、创建重开、键盘工具和大字号、导航、搜索与无障碍。深色模式另测展开和保存重开。 |
| macOS 与 iOS | 两个平台的 Debug 构建均通过。Mac [待办](after/mac-dark-todos.png)、[日历](after/mac-dark-calendar.png)、[看板](after/mac-dark-board.png)和[排期](after/mac-dark-schedule.png)有深色窗口夹具。 |
| 资料与边界 | check-r0.sh、check_capability_catalog.py、check-platform-boundaries.sh、check_reverse_coverage.py、Issue 与 Worktree 关系检查均通过。 |

测试中发现，分组的辅助功能标识会覆盖子输入框，导致任务标题无法被单独定位。取消分组标识后，自动化可以填写、保存并重新打开同一任务。另一次审计报告了文字裁切和两处分组标题对比度问题。调整项目名称布局、允许任务标题完整换行并提高标题对比度后，对比度、文字裁切、元素识别和描述的复测通过。

## 复现

使用项目构建脚本准备对应平台的 FFI，再按以下方式运行。替换 SIMULATOR_ID 为测试用 iPhone 的 UDID。截图保存在 Xcode 测试报告附件中。

```sh
xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
  -destination "id=$SIMULATOR_ID" -derivedDataPath build/DerivedData \
  -parallel-testing-enabled NO -only-testing:Kshift-iOS-PlannerTests \
  -only-testing:Kshift-iOS-PlannerUITests/MobileNavigationTests test
```

复测中发现触摸背景可能落到面板内，取消区域已限定在面板上方。切换源码改为单独的扩展工具。另一台 iPhone 18 Pro 模拟器出现过保存后键盘残留，重启后测试服务未连通。关闭前已先结束输入，在 iPhone 17e 浅色与深色模式均验证键盘消失。后续新建独立的 18 Pro 模拟器并通过深色模式保存、收键和重开测试，见 [#656 补充记录](https://github.com/Nea541/Kshift/issues/656)。

## 未覆盖和已知问题

- make check-build-governance 在 v0.8.0 和此分支上都指出四处命令缺少 DerivedData 参数。位置为 docs/evidence/issue-416-rich-text-live-preview/README.md 第 95 行、docs/evidence/project-tabs/README.md 第 75 行、docs/evidence/source-reader/README.md 第 78 行及 scripts/live-ui-mcp-scenario.sh 第 93 行。此次构建都使用 build/DerivedData。
- 未运行完整历史 iOS UI 套件。部分用例定位旧的桌面项目切换器和浮动按钮。实机安全区、真实触控和返回手势、真机键盘、DPR/GPU、生命周期、VoiceOver 人工走查和生产环境同步仍待验收。
- 本页记录 PR 阶段的测试。合并后的 CD 构建和 UX 验收尚未进行。
