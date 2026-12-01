---
slug: "/docs/r4-r5/evidence/2026-12-01-immutable-release-asset-rejection"
title: "R4/R5 immutable release asset rejection evidence"
type: "evidence"
status: "review"
updated: "2026-12-01"
keywords:
  - immutable releases
  - release asset
  - tag protection
  - release governance
  - GitHub API
description: "记录 published Preview/Stable 同名资产覆盖、tag update 和 tag delete 的实际拒绝结果。"
---

# R4/R5 immutable release asset rejection evidence

结论：在 `2026-12-01` UTC 的可复核测试中，已发布 Preview 和 Stable 的同名资产上传/覆盖均返回 HTTP `422`，错误为 `Cannot delete asset from an immutable release`。Stable `v0.2.0` 的 14 个资产在测试前后 SHA-256 完全一致。临时 `v*` tag 的真实更新和删除分别返回 HTTP `422`，临时 tag 已清理，ruleset 已恢复。

## 安全前置

| 检查 | 实际值 | 结果 |
| --- | --- | --- |
| 受控 Release | `v0.1.0-preview.4`，`draft=false`，`prerelease=true`，`immutable=true`，`published_at=2026-11-26T03:17:54Z` | 通过 |
| Stable Release | `v0.2.0`，`draft=false`，`prerelease=false`，`immutable=true`，`published_at=2026-11-27T06:39:24Z` | 通过 |
| Repository immutable releases | `{"enabled":true,"enforced_by_owner":false}` | 已启用 |
| Tag ruleset | ID `27386079`，`Protect version tags`，`active`，包含 `refs/tags/v*`，规则 `deletion`、`update` | 通过 |
| Tag bypass | `bypass_actors=[]`，`current_user_can_bypass=never` | 无法绕过 |
| Stable 资产基线 | `v0.2.0` 全部 14 个资产已下载并计算 SHA-256，同时与 API digest 比对 | 通过 |

测试没有修改 immutable releases 设置，没有移动任何已有 tag，也没有修改或删除 Stable 资产。上传探测使用从目标 Release 下载的相同字节，降低保护意外失效时的内容风险。

## 受控 Preview 同名资产覆盖

| 项目 | 值 |
| --- | --- |
| Release | `v0.1.0-preview.4` |
| 目标资产 | `release-notes.md`，asset ID `794126227` |
| 命令 | `GH_DEBUG=api gh release upload v0.1.0-preview.4 <downloaded-release-notes.md> --repo wyz541/Kshift --clobber` |
| 开始 / 结束 | `2026-12-01T06:36:41Z` / `2026-12-01T06:36:43Z` |
| CLI exit code | `1` |
| HTTP | `422 Unprocessable Entity` |
| API request ID | `D69F:197B8F:1164E43:1B8989C:6B0E6AFA` |
| API 阶段 | `DELETE /repos/wyz541/Kshift/releases/assets/794126227` |
| CLI 错误 | `HTTP 422: Validation Failed` |
| API 错误 | `Cannot delete asset from an immutable release` |
| SHA-256 前 / 后 | `97eaf0a1a71f31ea533e09823b37141cdf47a6cbf4c2121b39125aefe6e9662f` / `97eaf0a1a71f31ea533e09823b37141cdf47a6cbf4c2121b39125aefe6e9662f` |
| asset `updated_at` 前 / 后 | `2026-11-26T03:14:40Z` / `2026-11-26T03:14:40Z` |

`--clobber` 先尝试删除同名 asset；immutable release 在删除阶段 fail closed，因此没有进入重新上传阶段。

## Stable 同名资产覆盖

| 项目 | 值 |
| --- | --- |
| Release | `v0.2.0` |
| 目标资产 | `release-notes.md`，asset ID `799288901` |
| 命令 | `GH_DEBUG=api gh release upload v0.2.0 <downloaded-release-notes.md> --repo wyz541/Kshift --clobber` |
| 开始 / 结束 | `2026-12-01T06:38:58Z` / `2026-12-01T06:39:00Z` |
| CLI exit code | `1` |
| HTTP | `422 Unprocessable Entity` |
| API request ID | `D791:15ABCA:11E587F:1C1FD75:6B0E6B83` |
| API 阶段 | `DELETE /repos/wyz541/Kshift/releases/assets/799288901` |
| CLI 错误 | `HTTP 422: Validation Failed` |
| API 错误 | `Cannot delete asset from an immutable release` |
| 目标 SHA-256 前 / 后 | `eb3d45e40dc400fbc1feb411021b6902463edc97fb6707e278866820cb77b638` / `eb3d45e40dc400fbc1feb411021b6902463edc97fb6707e278866820cb77b638` |
| 全部 14 个资产 | 本地 SHA-256 前后一致；API digest、size、asset ID、`updated_at` 前后一致 |

### Stable 资产 SHA-256

| Asset | Before | After | Changed |
| --- | --- | --- | --- |
| `SHA256SUMS` | `a9dba0da6b8ff3440d5af477af50ae4d2d56011b5b768f9f6c4569ac5eff6bde` | `a9dba0da6b8ff3440d5af477af50ae4d2d56011b5b768f9f6c4569ac5eff6bde` | No |
| `kshift-0.2.0-macos-arm64.dmg` | `d9aa955b92f3571b8212c73d2f15eda6bc144f42c8c145be95c743e8ff14ffe5` | `d9aa955b92f3571b8212c73d2f15eda6bc144f42c8c145be95c743e8ff14ffe5` | No |
| `kshift-0.2.0-macos-arm64.zip` | `971d25da1b0486cb0368793259fb56670058b06db3fa40a6b9e3ee7c028062cb` | `971d25da1b0486cb0368793259fb56670058b06db3fa40a6b9e3ee7c028062cb` | No |
| `kshift-0.2.0-macos-runtime-evidence.json` | `05260a4dd01c1dd5a49c08026b07a4c4fe6a9f63b7ae359847f966f68f35c3a5` | `05260a4dd01c1dd5a49c08026b07a4c4fe6a9f63b7ae359847f966f68f35c3a5` | No |
| `kshift-0.2.0-server-macos-arm64.tar.gz` | `b406dcaf3b8e4bc64b739605fed9c310fa54ddfeb498703a56fbc9b8b916687b` | `b406dcaf3b8e4bc64b739605fed9c310fa54ddfeb498703a56fbc9b8b916687b` | No |
| `kshift-0.2.0-server-runtime-evidence.json` | `13f633ad2bb8e51f7b70d6db3deb77fa66bdb11ba28b48d31d8258d83c9a7cad` | `13f633ad2bb8e51f7b70d6db3deb77fa66bdb11ba28b48d31d8258d83c9a7cad` | No |
| `kshift-0.2.0-source.tar.gz` | `c3bfe7d3e8569e8139682c05eb5eface419706dccd2463cbbb13effe1bf6b063` | `c3bfe7d3e8569e8139682c05eb5eface419706dccd2463cbbb13effe1bf6b063` | No |
| `macos.fragment.json` | `531b03c8dc6b7a669c6ff8860ac5d344e5ac9451f0e9ea337f8124211956201f` | `531b03c8dc6b7a669c6ff8860ac5d344e5ac9451f0e9ea337f8124211956201f` | No |
| `release-evidence.json` | `ca2a6575ae4a0b08002b7d798148619539081e608ee6cccb7db9ca58e5819f10` | `ca2a6575ae4a0b08002b7d798148619539081e608ee6cccb7db9ca58e5819f10` | No |
| `release-manifest.json` | `986384a9ea50fe6f30945b914119abe34ab378723b47b7eb7b4390e49d80f0a9` | `986384a9ea50fe6f30945b914119abe34ab378723b47b7eb7b4390e49d80f0a9` | No |
| `release-notes.md` | `eb3d45e40dc400fbc1feb411021b6902463edc97fb6707e278866820cb77b638` | `eb3d45e40dc400fbc1feb411021b6902463edc97fb6707e278866820cb77b638` | No |
| `sbom.spdx.json` | `693c093ba3d6a7f2f562bc814c5b808e716e318fe2b0f44a18b658316ed4cc76` | `693c093ba3d6a7f2f562bc814c5b808e716e318fe2b0f44a18b658316ed4cc76` | No |
| `server.fragment.json` | `c4cac9569400f2c60df7bd4ba004e1332d2e33c5317fab5e78f8496dc9dcab3f` | `c4cac9569400f2c60df7bd4ba004e1332d2e33c5317fab5e78f8496dc9dcab3f` | No |
| `source.fragment.json` | `7a0cff94f3e90508239ec263b97acc7316b4de86ca56055e7c923aa53758d806` | `7a0cff94f3e90508239ec263b97acc7316b4de86ca56055e7c923aa53758d806` | No |

## Tag update / delete

第一次 no-op 探测使用相同 SHA，GitHub 返回 HTTP `200`；它没有改变 ref，也不能证明 update 保护，因此不计为 update 通过。随后使用新的临时 tag `v0.0.0-protection-forward-test-20261201t06421796107323z`，从 `611c34143373e038de11c01cf5552c0762870078` 尝试无 `force` 的快进更新到 `f45e32cf73811ddfdb68b71559131131e5675500`。

| 操作 | 命令 | 时间（UTC） | HTTP | Request ID | 错误文本 |
| --- | --- | --- | ---: | --- | --- |
| Update | `gh api -X PATCH repos/wyz541/Kshift/git/refs/tags/v0.0.0-protection-forward-test-20261201t06421796107323z --input update-request.json` | `2026-12-01T06:42:09Z` - `2026-12-01T06:42:11Z` | `422` | `D88C:32F14A:11E27DE:1C2CF61:6B0E6C42` | `Cannot update this protected ref.` |
| Delete | `gh api -X DELETE repos/wyz541/Kshift/git/refs/tags/v0.0.0-protection-forward-test-20261201t06421796107323z` | `2026-12-01T06:42:11Z` - `2026-12-01T06:42:12Z` | `422` | `D88F:165BA9:11AFBE0:1BF8E4E:6B0E6C43` | `Cannot delete this tag` |

请求体使用 `{"sha":"f45e32cf73811ddfdb68b71559131131e5675500","force":false}`。没有使用 force push。

## 清理状态

| 项目 | 结果 |
| --- | --- |
| 临时 tag 精确 exclusion | ruleset PUT HTTP `200`；仅把 `refs/tags/v0.0.0-protection-forward-test-20261201t06421796107323z` 放入 `exclude`，其他 `v*` 继续受保护 |
| 临时 tag 删除 | HTTP `204`，request ID `D899:AB2CD:11C9882:1C11A74:6B0E6C45` |
| Ruleset 恢复 | HTTP `200`，request ID `D89B:3049F2:11E5FAE:1C2DF8F:6B0E6C46` |
| Ruleset 读回 | `enforcement=active`、`exclude=[]`、`include=["refs/tags/v*"]`、`rules=[deletion,update]`、`bypass_actors=[]`，与测试前核心配置一致 |
| 临时 tag 清理后查询 | HTTP `404`，request ID `D8A0:1AB45E:121194E:1C616E0:6B0E6C48` |
| 现有远端 tags | `git ls-remote --tags origin` 前后 diff 为空 |
| Immutable releases 设置 | 未修改，仍为 `{"enabled":true,"enforced_by_owner":false}` |

## 未运行项

- 没有运行 GitHub Actions workflow；本任务使用直接 GitHub API/CLI 探测。因此“run”以 API request ID 和命令时间记录。
- 没有执行真实的 `force` tag update，也没有移动任何已有 tag。
- 没有修改、替换或删除任何已发布 Stable 资产内容。

## 风险与边界

- 为清理临时 `v*` tag，ruleset 短暂把该精确 ref 加入 `exclude`。窗口内其他 `v*` tag 仍受 update/delete 保护；随后恢复并读回一致。
- 相同 SHA 的 PATCH 是 no-op，返回 `200`，不能代替真实 update 保护测试；本证据使用不同且可快进的 SHA 完成真实更新探测。
- 本证据验证 GitHub immutable release 和 repository tag ruleset 的当前行为，不替代 release orchestrator 的 preflight、manifest 校验或未来设置变更监控。

原始机器可读记录保存在 [2026-12-01-immutable-release-asset-rejection.json](2026-12-01-immutable-release-asset-rejection.json)。
