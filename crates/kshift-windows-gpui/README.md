# Kshift Windows gpui 外壳

结论：本 crate 是 Windows Preview 客户端窗口。它负责人员排期、看板、日历、表格以及共用任务编辑器的渲染、焦点、键盘输入与临时 UI 状态。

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
| `KSHIFT_PROJECT_ID` | 项目 UUID。 |
| `KSHIFT_TLS_DOMAIN` | 可选 TLS server name。 |
| `KSHIFT_SMOKE_SECONDS` | 指定秒数后退出。用于无桌面 CI。 |

## 交互

- 使用顶部的人员排期、看板、日历、表格按钮切换视图。显式选择按项目保存在 `%LOCALAPPDATA%\Kshift\planner-views`，重启后恢复；无记录时默认打开人员排期。`--view schedule|board|calendar|table` 只覆盖本次启动，不改写已存选择；`--today YYYY-MM-DD` 固定测试时钟。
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

在本目录运行 `cargo test --bin kshift-windows-gpui`：gpui 测试窗口派发鼠标／键盘事件，验证重开、跨项目隔离、输入、拖放和冲突后的完整草稿。中文测试调用平台输入回调模拟预编辑与提交；Microsoft 拼音候选窗口及实键仍需真机验证。
