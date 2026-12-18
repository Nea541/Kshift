# Kshift Windows 客户端库

结论：本 crate 保存 Windows 客户端的快照模型、Workspace 状态、规划视图投影和人员排期布局。

## 结构

| 文件 | 作用 |
| --- | --- |
| `src/model.rs` | 解析 `kshift-ffi` 的 snapshot、Workspace 列表/快照/项目列表/候选用户 JSON，并兼容缺失或空字符串的 `Project.workspace_id`。 |
| `src/workspace.rs` | 当前 Workspace 状态、个人置顶与恢复、原子切换清理、Workspace 角色语义、严格命令 JSON 和中文错误恢复。 |
| `src/workspace_preferences.rs` | 按认证 `actorID` 隔离的本机 Workspace 与项目选择偏好。 |
| `src/planner.rs` | 看板、日历和表格的查询、排序和日期分组。 |
| `src/schedule.rs` | 人员排期布局。纯函数。 |
| `src/view_preferences.rs` | 按 `workspaceID + projectID` 保存最后显式选择的视图，并兼容旧的项目视图文件。 |
| `fixtures/snapshot.json` | 演示快照。用于本地预览和 Windows CI。 |
| `fixtures/planner-parity.json` | Rust 和 Swift 共用的搜索、标题和更新时间排序测试输入。 |
| `fixtures/planner-parity-snapshot.json` | 双端共用的 FFI 快照，覆盖规范等价标签和多日任务改派。 |

## Workspace 规则

- 服务端返回的 Workspace 列表按个人 Workspace 优先、团队名称/ID 稳定排序；个人空间始终置顶。
- 无有效持久化选择或已保存 Workspace 不可访问时恢复个人空间，不沿用旧项目或任务。
- 切换 Workspace 同步清空项目列表、选中项目、Workspace/项目快照与加载标记，并让旧异步结果因 generation 过期被忽略。
- 角色与能力文本（所有者/管理员/成员/访客）只用于呈现和隐藏假入口；服务端始终是权限和写命令的唯一裁决者。
- 命令信封通过严格 snake_case JSON 进入 `kshift-ffi`，包含 `client_id`、`command_id`、`workspace_id` 和乐观版本。

## 边界

- 本 crate 处理数据解析、视图投影、布局和本地偏好。它不依赖 gpui。
- 本 crate 不包含业务校验或权限裁决。命令走 FFI。
- gpui 窗口在 `crates/kshift-windows-gpui`。该 crate 是独立 workspace。

## 测试

```sh
cargo test -p kshift-windows
cargo clippy -p kshift-windows --all-targets -- -D warnings
```

布局与 Workspace 状态测试不需要 gpui，因此在 macOS 和 Linux 也能运行。
