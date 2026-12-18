# Kshift Windows gpui 外壳

结论：本 crate 是 Windows Preview 客户端窗口。它负责 Workspace 切换、Workspace 作用域项目导航、Workspace 管理、人员排期、看板、日历、表格以及共用任务编辑器的渲染、焦点、键盘输入与临时 UI 状态。

## 为什么是独立 workspace

`gpui` 会引入一个很大的 GUI 依赖树。如果把它放进根 workspace，根 `Cargo.lock` 必须包含全部 gpui 依赖。仓库多处使用 `--locked`，锁文件变更会影响 macOS 和 iOS 构建。

因此：

- 本 crate 使用空 `[workspace]`。
- 根 workspace 只包含 `crates/kshift-windows`，它没有 gpui 依赖。
- 本 crate 由 Windows CI 验证。

## 运行

```sh
cargo run --release -- \
  --snapshot ../kshift-windows/fixtures/snapshot.json \
  --today 2026-11-25
```

打开只读 fixture 任务详情：

```sh
cargo run --release -- \
  --snapshot ../kshift-windows/fixtures/snapshot.json \
  --today 2026-11-25 \
  --open-task aaaaaaaa-0000-4000-8000-000000000001
```

连接真实服务时设置：

| 变量 | 作用 |
| --- | --- |
| `KSHIFT_ENDPOINT` | gRPC endpoint。 |
| `KSHIFT_CA_PEM` | CA 文件路径。 |
| `KSHIFT_TOKEN` | Bearer token。 |
| `KSHIFT_ACTOR_ID` | 可选。已认证用户 UUID；用于按 actor 隔离并恢复本机 Workspace/项目选择。缺少时不写入跨身份偏好，重启回到个人空间。 |
| `KSHIFT_PROJECT_ID` | 可选。启动时的显式项目提示；用于现有 smoke 脚本定位项目所属 Workspace。正常启动不设置，按持久化选择或个人空间恢复。 |
| `KSHIFT_TLS_DOMAIN` | 可选 TLS server name。 |
| `KSHIFT_SMOKE_SECONDS` | 指定秒数后退出。用于无桌面 CI。 |

## Workspace 交互

- 启动或刷新先读取 Workspace 列表；个人 Workspace 固定置顶。有效持久化选择优先，否则恢复个人空间。
- 顶部 Workspace Switcher 为 44px 单行入口，显示色点、名称、个人/团队类型、角色语义与展开状态；菜单底部提供“新建工作区…”和“管理工作区…”。
- 项目导航只显示当前 Workspace 的项目。切换 Workspace 会立即清空旧项目、任务、编辑器、搜索与筛选，再加载目标 Workspace 的项目和快照；旧异步结果被 generation 拦截。
- Owner/Admin 可打开 General/Members/Permissions 管理面板：改名/改色、创建团队 Workspace、搜索已有用户、添加、变更角色与确认移除。Member/Guest 只读并显示“仅所有者/管理员可查看成员”；个人 Workspace 不提供添加成员。
- 服务端冲突保留草稿并刷新最新 Workspace 版本；最后 Owner、活跃任务指派阻止移除、无权限和服务端拒绝均显示中文错误与恢复动作。
- 键盘使用 `Tab`/`Shift+Tab` 在控件间移动，`Enter` 激活聚焦控件，`Esc` 关闭菜单、管理面板或新建表单。
- 视图选择按 `workspaceID + projectID` 保存；Workspace/项目选择按 `actorID` 保存。

## Accessibility 说明

当前锁定的 `gpui 0.2.2` 不包含 AccessKit/Windows UIA 树。Windows Workspace 控件统一调用 `accessibility::declare`，为每个渲染帧生成唯一的 `id / role / label / value` 语义清单，并由 `workspace_interaction_tests` 校验无重复、无空值。

该清单不等同于真实 Windows UIA 树；真实屏幕阅读器审计仍为“未运行”，需要在工具链升级到支持 AccessKit 的 gpui 后接入平台桥。没有把语义清单伪报为已通过 UIA 验收。

## 交互

- 使用顶部的人员排期、看板、日历、表格按钮切换视图。显式选择按 Workspace 项目保存在 `%LOCALAPPDATA%\Kshift\planner-views`，重启后恢复；无记录时默认打开人员排期。`--view schedule|board|calendar|table` 只覆盖本次启动，不改写已存选择；`--today YYYY-MM-DD` 固定测试时钟。
- 看板和日历共用所选项目日期；切换到表格可查看全项目匹配任务。三种视图共用搜索和负责人、状态、优先级、标签筛选。
- 看板按负责人分列并保留手动顺序；连接服务后，拖到人员列会替换任务负责人，拖到未分配列会清空负责人，不改日期。发生冲突时可在编辑器刷新并确认后重试。
- 日历日期详情按优先级再按手动顺序；跨项目时区午夜后，“今天”会更新但不会更改当前选中日期。表格支持四种排序。
- 搜索框支持 Windows IME 预编辑和候选提交，以及方向键、Shift+方向键和 Ctrl+A 选择文本；仅已提交的文本参与筛选。
- 点击任务条、卡片或表格行，或使用 `Tab` 聚焦卡片／表格行后按 `Enter`，打开同一编辑器。
- 表格行聚焦后，`↑` / `↓` 按当前排序和筛选结果逐行移动，到首尾停住。滚轮可暂时把聚焦行移出视区；在首行按 `↑` 或末行按 `↓` 会滚回该行，不改变焦点。方向键或 `Tab` / `Shift+Tab` 到达视区外的行，或刷新后当前任务移出视区时，表格会滚动显示该行。
- `Esc` 关闭；`Ctrl+S` 保存。
- `Tab` 在标题、说明和计划日期之间切换。
- 方向键、Home、End、Backspace、Delete 和粘贴编辑当前文本字段。
- `--snapshot` / `KSHIFT_SNAPSHOT` 永远是只读 fixture。
- server 模式保存 typed `update_task` command。

## 边界

- 业务数据和写入只来自 `kshift-ffi::host`。
- 本 crate 不依赖 `kshift-client`、`tonic`、`sqlx`。
- 版本冲突保留用户草稿，并要求显式刷新，不自动重放。
- 不使用 Liquid Glass。内容区使用纯色高对比底板。
- 1280×800 / 150% 截图必须在 Windows 桌面环境单独验收。

在本目录运行 `cargo test --bin kshift-windows-gpui`：gpui 测试窗口派发鼠标／键盘事件，验证 Workspace 切换隔离、管理面板、重开、跨项目隔离、输入、拖放和冲突后的完整草稿。中文测试调用平台输入回调模拟预编辑与提交；Microsoft 拼音候选窗口及实键仍需真机验证。
