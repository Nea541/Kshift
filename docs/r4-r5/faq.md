---
slug: "/docs/r4-r5/faq"
title: "R4/R5 FAQ"
type: "reference"
status: "review"
updated: "2026-12-02"
keywords:
  - 运维
  - 发布
  - 备份
  - RBAC
description: "回答 R4/R5 基座的常见使用和安全问题。"
---

# R4/R5 FAQ

## 为什么工具拒绝创建未加密备份？

Stable 备份必须离开开发机。未加密备份可能暴露任务、人员、附件元数据和审计记录。`--allow-unencrypted` 只用于一次性恢复演练。

## 数据库密码放在哪里？

数据库密码只放在 macOS Keychain 或 root 管理的受限环境文件中。密码不得进入仓库、命令行、日志、Release 资产或备份元数据。

## 为什么 Stable 现在是关闭的？

`release/policy.json` 的 `decision_status` 是 `pending`。macOS 和 iOS 的分发方式、签名身份和审批人尚未决定。Stable 合并器会拒绝生成 `stable-ready` manifest。

## 怎样给项目添加成员？

使用 `kshift-ops rbac grant`。项目角色只有 `viewer`、`editor` 和 `admin`。服务端必须继续执行最终鉴权。

## 为什么管理界面不能执行任意 SQL？

任意 SQL 会绕过最小权限、数据脱敏和审计边界。管理命令只允许固定视图和分页参数。

## 恢复后客户端为什么要求刷新？

恢复后的数据库 revision 可能落后或跳变。客户端必须丢弃旧 snapshot，重新获取完整 snapshot。

## 发布失败后是否重新构建全部平台？

不重新构建。只重跑失败平台的同一个 candidate context。所有成功 fragment 必须继续使用同一 source commit。

## 是否可以覆盖已发布资产？

禁止。发现问题时发布新的 patch 版本。Stable 标签和资产保持不可变。

## 日志轮转在哪里配置？

配置位于 `ops/newsyslog/com.wyz541.kshift.conf`，安装到 `/etc/newsyslog.d/com.wyz541.kshift.conf`。模板使用 `G` 展开 Kshift 日志 glob、`J` 压缩归档、`N` 避免向无关 syslogd 发信号，并由安装器在目标主机上实际校验配置。真实轮转仍属于 #181 的系统验收。

## GitHub 同步默认会运行吗？

不会。只有设置 `KSHIFT_GITHUB_ENABLED=true`、配置 GitHub App connection，并为用户建立有效的 GitHub App authorization 后，后台 worker 才会轮询。Webhook relay 在本版本中默认关闭且配置为拒绝启用。

## 为什么项目成员仍可能看不到 GitHub Issue 或 PR？

Kshift 使用项目角色、用户 GitHub repository permission 和 App installation permission 的交集。项目角色允许不代表用户拥有对应 GitHub 仓库访问权；用户授权超过 5 分钟且无法在线验证时，GitHub-derived 内容会隐藏为 `permission_unverified`。

## GitHub 超时后为什么没有立刻显示成功？

GitHub 原文和投影会保留最后成功时间并显示 freshness。连接失效、权限撤销或对账失败分别进入 `unauthorized`、`stale` 或 `error`，不会把旧数据伪装成 fresh。完整对账未完成时也不会删除未扫描对象。

## 右侧 Peek 和 GitHub 原文窗口有什么区别？

右侧 Peek 展示 Kshift 加工后的项目上下文、关系和下一步动作。独立原文窗口只展示 GitHub body、comments 和来源元数据；Kshift context 放在单独侧栏并标记“不是 GitHub 原文”。两者不能把 summary 或 AI 结论混进原文。

## 同一 Issue 可以打开多个原文窗口吗？

可以。macOS 默认按 source identity 聚焦已有窗口；`⌘⇧O` 或“复制窗口”会显式创建第二个实例。不同项目、不同 Issue/PR/Discussion 可以同时打开。关闭窗口不会改变项目 Tab、筛选、滚动或 Peek 状态。

## 原文显示 stale 或 unauthorized 时还能看吗？

`stale` 可以显示最后一次成功 projection，但必须显示最后同步时间，不能当作当前事实。`unauthorized`、`permission_unverified` 和 `deleted` 会隐藏 GitHub-derived body/comments；需要重新授权、请求仓库权限或到 GitHub 核对对象状态。

## 如何启用 GitHub 写入？

必须同时设置 `KSHIFT_GITHUB_ENABLED=true` 和 `KSHIFT_GITHUB_WRITE_ENABLED=true`，并确保 Kshift 用户、GitHub App installation 和用户 GitHub 授权都有目标 repository 的写权限。只设置写入开关会在启动时被拒绝。共享 SwiftUI 入口位于 Work List（Issue、Discussion、已有 branch 的 PR）和 WorkItemPeek（comment、label、assignee、milestone、close/reopen）；所有提交仍必须经过显式确认和 server operation。

## 为什么 GitHub 写入显示 unknown，而不是 failed？

timeout、5xx 或损坏响应发生时，GitHub 可能已经执行了写入。Kshift 不会自动重复创建 Issue、Discussion、comment 或 PR。请先执行 reconcile；如果确认无法恢复且业务不再需要该操作，再显式 abandon。403 才算明确的 permission failure，429 会按 rate limit 时间重试。

## 哪些 GitHub 写入被支持？

支持创建 Issue/Discussion、comment、替换 label/assignee、设置 milestone、close/reopen Issue，以及从已有分支创建 PR。Merge、删除对象或仓库、branch create/rewrite、force push、权限和 App 设置写入不在 v1 范围内。

## GitHub 写入审计会保存正文或 token 吗？

不会。审计保存 bounded 请求摘要、body SHA-256、Kshift/GitHub actor、结果 identity、response digest 和稳定错误分类。token、完整 body、raw webhook 和 operation payload 不进入审计。

## 项目 Tab 和项目切换有什么区别？

一个项目 Tab 是固定的项目追踪上下文。切换 Tab 会恢复该项目的视图、筛选、选中事项和阅读状态；Sidebar 顶部的项目切换器用于把当前 Tab 切换到另一个项目。同一项目不会重复打开多个追踪 Tab。关闭 Tab 不会删除项目。

## Work List 会恢复滚动位置和右侧 Peek 吗？

会。Work List 按 `tabID + projectID` 在本机保存选中事项、Peek 是否打开，以及 List、Table、Board 和 Timeline 各自稳定的滚动锚点。切换项目 Tab 或重启应用后会恢复真实 SwiftUI 滚动位置。若选中对象已删除或失去权限，Kshift 会清除无效 Peek 并显示降级提示；仅被当前筛选排除的有效对象不会丢失恢复状态。

## GitHub 导入现在包含哪些步骤？

Project Launcher 会依次检查 GitHub App connection、当前用户 GitHub authorization、Repository candidate、目标项目和 binding。Repository 列表只包含 App installation 与用户 repository permission 交集内的仓库；UI 不直接访问 GitHub HTTP。

## 为什么看不到某个私有 Repository？

请确认 Kshift 项目角色、GitHub App installation repository selection 和当前用户的 GitHub repository permission 同时允许访问。缺少授权时界面会显示重新授权或管理员配置入口，而不是列出未授权仓库。

## 重复导入同一个 Repository 会怎样？

Kshift 使用 `(host, repository_id)` 稳定去重。若 Repository 已有 active binding，会返回原项目和 binding，并聚焦已有项目 Tab；不会创建重复项目、binding 或追踪 Tab。

## 首次回填为什么不是一瞬间完成？

binding 创建和首次回填是两个阶段。界面会显示 completed/total/pending stream checkpoint、最新 run 状态和对象计数；只有完整 checkpoint 完成后才显示 fresh。失败时保留项目、binding 和已有 projection，并提供 retry/reconcile。

## 为什么项目 Tab 显示“同步已过期”或“需重新授权”？

`stale` 表示最后一次成功同步超过 freshness 预算；`unauthorized` 表示 connection 或用户授权失效。stale/error 可以手动对账；unauthorized 需要重新授权。界面不会把旧 GitHub 数据伪装成 fresh，也不会在未授权时展示 GitHub-derived 内容。

## GitHub 写入界面如何避免伪成功？

确认 sheet 会展示目标对象、仓库、操作摘要、Kshift/GitHub 权限和来源版本；PR 还会分别展示 Head/Base branch 并提示只使用已有 branch，Kshift 不创建、改写或合并 branch。只有用户点击“确认并提交”才创建 operation。pending 只显示轮询状态；unknown 显示 Reconcile、打开 GitHub 和人工结束，不提供自动重复创建。
