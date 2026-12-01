---
slug: /runbooks/local-bearer-tokens
title: 首版内网 bearer token 运行手册
type: guide
status: active
updated: "2026-12-01"
owner: "@wyz541"
keywords:
  - 认证
  - 凭据轮换
  - 撤销
description: 首版内网本地凭据发放、轮换、撤销和故障恢复步骤。
---

# 首版内网 bearer token 运行手册

适用范围：首版 Kshift 内网服务、Unix 服务账户、TLS gRPC。身份来源见 [DEC-017](https://github.com/wyz541/Kshift/issues/173) 和 [KS-OPS §4](../specs/operations.md#4-安全与隐私)。不适用于公网、LDAP、SSO 或应用内登录。

## 首次发放

1. 由部署操作者核对用户身份，准备其独立的 `kshift.app_user` 记录与 UUID（首次管理员可按 [README](../../README.md#服务启动) 使用 `bootstrap-user`）。只授予必要的项目成员角色；普通用户不使用全局管理员。记录用户 ID、授权范围、审批人和发放时间，不记录凭据。
2. 每次发放从操作系统的安全随机源生成 32 字节。用受控的秘密管理工具传递给该用户，例如经核对身份后发放仅该用户可访问的一次性保险库条目。不要共享凭据；不要将 token 放进聊天、工单、终端录屏、命令行参数、shell 历史、URL、应用配置示例或日志。
3. 如需通过 CLI 发放，在受信任账户的私有目录中生成临时文件，用 stdin 取 SHA-256。不要执行 `cat`/`echo` 打印凭据；关闭 shell xtrace，禁止终端录制。以下路径只供操作者的当前发放流程使用：

   ```sh
   set +x
   umask 077
   issue_dir=$(mktemp -d "$HOME/.kshift-token.XXXXXX")
   openssl rand -hex 32 > "$issue_dir/token"
   kshift-server hash-token < "$issue_dir/token" > "$issue_dir/sha256"
   ```

   通过保险库的受控文件导入方式分发 `token`；仅将 `sha256` 导入认证配置。操作完成后从发放主机移除这两个临时文件和目录（包括失败中止时），不要把它们放入同步、备份或构建目录。服务端 auth JSON **只**含摘要和 UUID，不保存原始 token：

   ```json
   {"tokens":[{"sha256":"<64 hex characters>","user_id":"<user UUID>"}]}
   ```

4. 在 `KSHIFT_AUTH_FILE` 同一目录，以服务账户和 `umask 077` 创建暂存文件，校验 JSON 和预期用户清单。每个用户至多一条记录，摘要不能重复。校验新文件是**服务账户属主、精确 `0600` 的普通文件**；文件名与各级目录不使用符号链接或 `..`。建议直属目录由服务账户持有、权限为 `0700`；所有父级目录必须可由服务账户读取和遍历、由服务账户或 root 持有且不允许 group/other 写入。Linux 与 macOS 都要检查额外 ACL 没有放宽权限（macOS 可用 `ls -lde`），不能把配置放进共享或临时目录。将绝对物理路径写进 `KSHIFT_AUTH_FILE`（macOS 用 `pwd -P` 确认，避免 `/var` 等别名）。暂存文件同样保护；避免留下编辑器交换文件、备份版本或旧名单。
5. 按下文停服、替换并启动；通知用户从私有保险库通过受控客户端启动器注入 `KSHIFT_TOKEN`，并配置 TLS CA 和 endpoint 后重新启动客户端。不要在交互 shell 键入 `export KSHIFT_TOKEN=...` 或把 token 持久化到 shell 配置文件。启动环境只是传递方式，不是秘密保管库。

## 常规轮换

1. 生成新的独立随机 token。暂存新名单，用同一个用户 UUID 的新摘要**替换**旧摘要，其他用户条目不变。不要同时保留新旧摘要。可以在维护窗口前私下安排交接，但新 token 只有重启成功后才生效。
2. **停 → 确认退出 → 替换 → 启动**（全部实例，无新旧进程并存）：
   - 停止服务并暂停 supervisor 自动重启。系统 LaunchDaemon 可按部署配置使用 `sudo launchctl bootout system /Library/LaunchDaemons/com.wyz541.kshift.server.plist`；其他部署用对应 supervisor 的 stop。直接运行的单进程发送 `SIGTERM`，等待退出。记录旧 PID、旧进程退出及监听端口关闭；仅发送信号或仅收到健康探针失败都不足以证明完成。确认已打开的订阅收到结束或连接断开。若优雅停止未在维护窗口内完成，由操作者通过 supervisor 强制停止**旧实例**并确认退出，再继续。若有写请求在途，先核对结果再用原 command ID 重试，避免重复提交。
   - 确认文件属主、模式和目录后，在同目录将暂存文件 rename 到 `KSHIFT_AUTH_FILE`（如服务账户执行 `mv -f "$staged" "$KSHIFT_AUTH_FILE"`）。不直接改正在使用的文件。**文件只在启动读取；修改、chmod、SIGHUP 均不是热重载。**
   - 原 supervisor 启动，例如 `sudo launchctl bootstrap system /Library/LaunchDaemons/com.wyz541.kshift.server.plist`，或按原环境启动 `kshift-server serve`。服务遇到不安全文件、权限或解析错误会拒绝启动；修复新文件再重试。确认 TLS 健康检查通过，并用有授权的新 token 验证一次读请求及事件订阅；核对另一个未轮换用户仍正常、有授权用户访问其他项目仍被拒绝。旧 token 向新进程发起请求或订阅都应返回 `UNAUTHENTICATED`（不要为验证而取回真实泄漏值；其负向场景用非生产凭据演练）。
3. 通知所有客户端重连；此次操作**会中断所有连接和订阅**，不限于被轮换用户。客户端用正确凭据从最后处理的 revision 续订；若服务返回 reset，再取快照。禁用旧保险库版本及相关交付链接。证据只记录时间、脱敏用户 ID、文件属主/模式、旧进程退出及检查状态，不存储 token、摘要、完整 metadata 或日志转储。

## 泄漏或离职撤销

1. 立即停止并隔离所有仍接受该凭据的旧服务实例；不要等下一维护窗口，不要只编辑文件，也不要只在数据库停用账号：已认证的旧订阅不能仅凭这些操作视为结束。确认旧进程和旧订阅都已终止；若不能立即确认，保持端点隔离并由值班人员升级处置。
2. 从新名单移除涉事条目。若用户离职或账户本身已不可信，通过受控的数据库管理路径禁用用户（将 `kshift.app_user.is_active` 置为 `false`，按 UUID 核对仅更新预期的一行）并撤销不再需要的项目权限；不要为测试恢复旧身份。仅 token 泄漏而身份仍可信时，可在核实后另发新 token。移除最后一个条目时使用 `{"tokens":[]}`：服务可以启动并提供健康检查，但拒绝所有应用凭据。
3. 按常规轮换的停止确认、原子替换、启动及验证顺序恢复服务。撤销范围包括保险库旧版本、分发链接和已配置的客户端。根据事件范围轮换其他可能暴露的凭据。已被用户接收或缓存的数据不能通过撤销收回；在途数据也可能已发送。记录受影响的账户、范围和时间段，不在事件记录粘贴秘密。
4. **回滚只能回退二进制或恢复安全配置。** 从可信用户清单重新生成认证文件，继续排除所有泄漏或已撤销的摘要。不可用旧文件整体覆盖，也不可临时恢复旧 token、跳过权限检查或关闭 TLS。不能确认安全时保持停服，必要时先使用空名单。

## 非生产复验

执行 `cargo test -p kshift-server --test token_lifecycle`（设置 `TEST_DATABASE_URL` 指向可创建/删除临时库的 PostgreSQL 18；需要 OpenSSL）。该测试在本机 loopback 生成临时 CA、独立随机 token 和专用数据库；真实进程经 TLS 完成验证与受控重启。不要将生成的临时密钥、认证文件或服务日志加入证据。目标主机的独立服务账户及系统 LaunchDaemon 安装验收由 [#181](https://github.com/wyz541/Kshift/issues/181) 单独执行。
