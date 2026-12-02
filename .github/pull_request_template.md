## 结论

写一句话说明本 PR 完成什么。

## 追踪

- Issue: `Closes #N` or `Part of #N`
- Active Spec: [Active Spec 索引](https://github.com/wyz541/Kshift/blob/main/docs/specs/index.md)
- Project Workflow: [Workflow](https://github.com/wyz541/Kshift/blob/main/docs/workflow.md) and [workflow.drawio](https://github.com/wyz541/Kshift/blob/main/docs/workflow.drawio)
- Decision Issue:
- Contract:

## Capability 合同

- Capability ID：`<catalog ids>`，或 `不适用；原因`
- Catalog snapshot：`capabilities/catalog.v1.json @ <sha256>`，并注明 `check_capability_catalog.py` 结果
- CLI 成功路径：`kshift-cli call <capability>` 的命令、stdout/exit code，或 `不适用；原因`
- 跨适配器测试：client / FFI / Core API / MCP / UI 中受影响路径及实际测试
- UI mapping：`capabilities/ui-map.v1.json` 中新增或更新的 mapping id
- UI-only 例外：`capabilities/ui-exceptions.v1.json` 条目，或 `无`

## 工作区与清理

- Worktree path:
- Branch:
- Evidence migration:
- Generated artifacts:
- Cleanup audit:
- Cleanup approval:
- Cleanup result:
- Issue closure: `manual` or `automatic`

## 变更

-

## 验收证据

本节是 PR 的默认证据入口。PR 评论可以补充证据，但不能成为唯一证据，也不能替代本节。

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| R0 docs | `./scripts/check-r0.sh` | 待运行 |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | 待运行 |
| UI capability boundaries | `./scripts/check-platform-boundaries.sh` | 待运行 |
| PR capability evidence | `python3 scripts/check_pr_capability_evidence.py --body-file <pr-body.md>` | 待运行 |
| Cross-adapter tests | `<命令>` | 待运行 |
| CLI success path | `<命令与 exit code>` | 不适用或待运行 |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | 待运行 |

## 用户可见文档影响

- 不适用；原因：

## 风险与回滚

- 影响范围：
- 风险：
- 回滚：

## 未覆盖

- 无

## 检查

- [ ] 已链接主 Issue。
- [ ] PR 使用 `Closes #N` 或 `Part of #N`。
- [ ] 已链接 Active Spec。
- [ ] 已链接 Decision Issue。
- [ ] 已记录 Worktree 路径和 branch，或已写明不适用原因。
- [ ] Worktree 交付已使用 `Part of #N`。
- [ ] 唯一证据已迁移，生成物清理结果已记录。
- [ ] 需要删除的 Worktree 或 branch 已有 `@wyz541` 的明确批准。
- [ ] 已准备 `kshift-close-gate` 记录，并计划通过 `make close-issue` 关闭。
- [ ] Active Spec 已更新或已写明无需更新原因。
- [ ] 合同变更兼容或已新增版本。
- [ ] 已登记 capability id，或已写明本 PR 不涉及产品能力及原因。
- [ ] 已记录 catalog snapshot 与实际校验结果。
- [ ] PR 的 `## Capability 合同` 已通过自动 evidence 校验。
- [ ] 受影响的 CLI、跨适配器和 UI mapping 证据已运行；未运行项写明原因。
- [ ] 新增 UI-only 例外仅为纯呈现状态，且包含 owner、原因、替代验收和 180 天内复核日期。
- [ ] 没有秘密或敏感数据。
- [ ] 验收证据来自实际运行。
- [ ] 未运行的检查没有写成通过。
- [ ] 已判断文档、FAQ 或 Release note 的影响。
