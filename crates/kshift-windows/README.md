# Kshift Windows 客户端库

结论：本 crate 保存 Windows 客户端的快照模型、规划视图投影和人员排期布局。

## 结构

| 文件 | 作用 |
| --- | --- |
| `src/model.rs` | 解析 `kshift-ffi` 的 snapshot JSON。 |
| `src/planner.rs` | 看板、日历和表格的查询、排序和日期分组。 |
| `src/schedule.rs` | 人员排期布局。纯函数。 |
| `src/view_preferences.rs` | 设备本地、按项目保存最后显式选择的视图。 |
| `fixtures/snapshot.json` | 演示快照。用于本地预览和 Windows CI。 |
| `fixtures/planner-parity.json` | Rust 和 Swift 共用的搜索、标题和更新时间排序测试输入。 |
| `fixtures/planner-parity-snapshot.json` | 双端共用的 FFI 快照，覆盖规范等价标签和多日任务改派。 |

## 边界

- 本 crate 处理数据解析、视图投影、布局和本地视图偏好。它不依赖 gpui。
- 本 crate 不包含业务校验。命令走 FFI。
- gpui 窗口在 `crates/kshift-windows-gpui`。该 crate 是独立 workspace。

## 测试

```sh
cargo test -p kshift-windows
```

布局测试不需要 gpui，因此在 macOS 和 Linux 也能运行。
