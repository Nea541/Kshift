# Kshift 服务部署

结论：安装脚本把每个版本放入独立目录。脚本用 `launchd` 启动服务。备份、健康和日志轮转由独立任务运行。

## 路径

| 类型 | 路径 |
| --- | --- |
| 安装根目录 | `/Library/Application Support/Kshift` |
| 版本目录 | `/Library/Application Support/Kshift/versions/<version>` |
| 当前版本 | `/Library/Application Support/Kshift/current` |
| 环境文件 | `/Library/Application Support/Kshift/etc/kshift.env` |
| 备份目录 | `/Library/Application Support/Kshift/backups` |
| 日志目录 | `/Library/Logs/Kshift` |
| LaunchDaemon | `/Library/LaunchDaemons/com.wyz541.kshift.*.plist` |
| Trusted automation binaries | `/Library/Application Support/Kshift-trusted` |
| Root-only automation credential directory | `/Library/Application Support/Kshift-secrets` |
| Workflow Automation environment file (Linux) | `/etc/kshift/workflow-automation.env` |

普通认证文件必须使用绝对物理路径，由运行服务的账户持有并设置为 `0600`。发放、受控重启、轮换和撤销见[本地 bearer token 运行手册](../docs/runbooks/local-bearer-tokens.md)。Workflow Automation 的 executor bearer 是唯一例外：它由 root 持有，放在 root-owned `0700` 目录中并保持 `0600`；只有受信 launcher 在权限降级前打开它，再通过继承 FD 交给 executor。

日志目录由 root 持有、专用服务组可遍历，文件由服务用户持有并固定为 `0640`；安装器用目录 fd、`O_NOFOLLOW`、`fstat`、`fchmod`、`fchown` 创建日志，并通过 `acl_set_fd` 清除目录和已有文件 ACL 后再验证，服务用户不能通过替换路径制造 symlink race。

## Workflow Automation trusted launcher

Release bundle 的 `libexec/` 包含 `kshift-workflow-automation`、`workflow-automation-launcher` 和 ACL helper。启用 automation 前，由部署管理员把这些文件安装到 `/Library/Application Support/Kshift-trusted`，全部 root-owned 且不能由服务账户改写；不得设置 SUID/SGID 或 Linux file capabilities。launcher 必须以 `/usr/bin/python3 -I` 启动，并自行校验可信目录、launcher 和 `acl.py` 的 owner/mode/ACL。Linux systemd 模板传入的 `--environment-file` 必须是 root-owned `0600` 普通文件、无 symlink/ACL；不要使用 systemd `EnvironmentFile=` 预先注入该文件，且只包含 HTTPS endpoint、绝对 CA 路径和可选 TLS domain；CA 文件为 root-owned `0644`。

```bash
sudo install -d -o root -g wheel -m 0755 '/Library/Application Support/Kshift-trusted'
sudo install -o root -g wheel -m 0755 libexec/kshift-workflow-automation \
  '/Library/Application Support/Kshift-trusted/kshift-workflow-automation'
sudo install -o root -g wheel -m 0755 libexec/workflow-automation-launcher \
  '/Library/Application Support/Kshift-trusted/workflow-automation-launcher'
sudo install -o root -g wheel -m 0644 libexec/acl.py \
  '/Library/Application Support/Kshift-trusted/acl.py'
sudo install -d -o root -g wheel -m 0700 '/Library/Application Support/Kshift-secrets'
sudo install -o root -g wheel -m 0600 /secure/source/workflow-automation.token \
  '/Library/Application Support/Kshift-secrets/workflow-automation.token'
```

`deploy/install.sh` 不会创建或轮换 executor bearer，也不会自动安装 workflow automation LaunchDaemon。固定命令、允许的 endpoint 和运行参数必须由独立部署/IaC 流程渲染 [launchd 模板](../ops/launchd/com.wyz541.kshift.workflow-automation.plist.example)，并在 policy 观察通过后才启用。不要把 bearer 写入 launchd plist、环境文件、shell 参数或日志。

## 安装前检查

1. 创建专用服务用户和专用主组，例如 `_kshift:_kshift`；不得使用开发用户、root、`staff`、`wheel`、`admin` 或任何有第二个成员的组。服务用户不得额外属于 `staff`、`wheel`、`admin` 等共享组。安装器会读取 `dscl` 的主 GID 和组成员表，任何查询失败或共享组成员都会 fail closed。
2. 把数据库 URL 写入仅服务用户可读、权限为 `0400` 或 `0600` 的环境文件。
3. 准备 `age` 公共密钥文件。
4. 使用 `kshift-ops db migrate` 创建迁移前备份。
5. 确认 schema 版本与发布 manifest 一致。
6. 确认服务二进制带 `bin/kshift-server` 和 `bin/kshift-ops`。

环境文件只接受每行一个 `KSHIFT_*` 键值（`PATH` 是唯一允许的非前缀键），不接受命令替换、glob 或 shell 片段。源文件直属目录不得允许 group/other 写入，文件不得有 ACL；安装器通过 `O_NOFOLLOW` 读取源文件并在 root-owned staging 中冻结内容后再安装为服务用户 `0600`。已安装文件还要求直属目录由 root 或服务用户持有；数据库密码只在受限文件中保存。

```bash
KSHIFT_DATABASE_URL='postgresql://kshift_app@db/kshift'
KSHIFT_BACKUP_DATABASE_URL='postgresql://kshift_backup@db/kshift'
KSHIFT_AUTH_FILE='/secure/path/kshift-auth.json'
KSHIFT_TLS_CERT_PATH='/secure/path/server.crt'
KSHIFT_TLS_KEY_PATH='/secure/path/server.key'
# Optional and default-off; automate only after policy/IaC enrollment.
KSHIFT_WORKFLOW_AUTOMATION_ENABLED='false'
KSHIFT_WORKFLOW_AUTOMATION_AUTH_FILE='/secure/path/kshift-automation-auth.json'
# Default-off; requires automation and GitHub writes to be enabled.
KSHIFT_WORKFLOW_AUTOMATION_BOT_WRITE_ENABLED='false'
# The trusted launcher passes the executor bearer as an inherited FD >=3.
# KSHIFT_AUTOMATION_TOKEN_FD=3
PATH='/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin'
```

`PATH` 是唯一允许的非 `KSHIFT_*` 键；它让 launchd 启动的 health 和 backup 任务能找到 `psql`、`pg_dump` 等工具。其他非 `KSHIFT_*` 键一律拒绝。

## 安装

```bash
sudo deploy/install.sh \
  --bundle dist/kshift-0.1.0-server-macos-arm64 \
  --service-user _kshift \
  --env-file /secure/path/kshift.env \
  --version 0.1.0 \
  --source-commit "$(git rev-parse HEAD)" \
  --age-recipient-file /secure/path/age-recipient.txt
```

安装脚本执行以下动作。

1. 入口先把 root PATH 固定为 `/usr/bin:/bin:/usr/sbin:/sbin`，检查参数和文件权限。
2. 复制版本文件。
3. 原子切换 `current` 符号链接。
4. 渲染并校验 LaunchDaemon plist。
5. 预创建所有运行日志为服务用户 `0640`，避免 launchd 首次创建 `0644` 文件。
6. 渲染并解析 `newsyslog` 配置；glob 使用 `G`，不向无关 syslogd 发信号使用 `N`。
7. 启动服务和定时任务，确认 system LaunchDaemon 的 PID 属于服务用户；健康命令通过服务用户执行，不把服务用户的 `PATH` 传入 root。
8. 检查该 PID 实际拥有的监听端口、数据库和磁盘；传入 `--health-url` 时同时检查 HTTP 健康端点。安装/启动/健康任一步失败会恢复旧 `current`、环境文件、plist 和 newsyslog，并 bootout 新服务；恢复失败时保留并打印 root-owned staging/tool 路径，返回 `70`。

安装后的 `newsyslog` 轮转只完成静态配置校验。实际轮转、压缩、权限保持和 launchd 写日志行为必须在目标主机执行，仍属于 #181 的系统验收范围。

## 卸载

**警告：** 卸载会停止服务。默认保留数据库、备份和日志。

```bash
sudo deploy/uninstall.sh --confirm
```

**警告：** `--purge-data` 永久删除安装版本、备份和日志；数据库和服务账户不会删除。执行前先验证备份和恢复。

```bash
sudo deploy/uninstall.sh --confirm --purge-data
```

## 版本回滚

**警告：** 只有新旧版本使用兼容 schema 时，才能原地回滚应用二进制。

```bash
sudo deploy/rollback.sh --version 0.0.9 --allow-schema-compatibility
```

schema 不兼容时，恢复迁移前备份。不要只替换二进制。回滚后的 PID owner、监听端口、数据库或可选 HTTP 健康检查失败时，脚本会恢复原 `current` 版本并再次启动旧版本；恢复或旧版本健康检查失败时返回 `71` 并输出 `rollback-failed` 诊断。

## 未加密备份例外

`--allow-unencrypted-backup` 会让三个定时备份 plist 使用 `--allow-unencrypted`，不再传入不存在的 age 文件，但备份文件为明文。该模式只用于受控临时环境，不能作为 Stable 备份证据。

## 当前验收边界

本目录现在可以通过离线测试覆盖参数、严格环境解析、plist 渲染、日志预创建、glob/权限配置和安全失败路径。开发机不会执行系统安装；#181 的非开发 macOS server、root 安装、重启恢复、系统维护进程 kill/restart 和真实 `newsyslog` 轮转仍为 **NOT RUN**。
