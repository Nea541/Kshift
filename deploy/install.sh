#!/bin/zsh
set -euo pipefail
PATH='/usr/bin:/bin:/usr/sbin:/sbin'
export PATH

script_dir="$(cd "$(dirname "$0")" && pwd)"
source "$script_dir/lib.sh"

usage() {
  printf '%s\n' \
    'Usage: sudo deploy/install.sh --bundle DIR --service-user USER --env-file FILE --version VERSION --source-commit SHA [--age-recipient-file FILE] [--health-url URL] [--minimum-free-gib N] [--allow-unencrypted-backup]'
}

bundle=''
service_user=''
env_file=''
version=''
source_commit=''
age_recipient_file=''
health_url=''
allow_unencrypted_backup='no'
minimum_free_gib='10'
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bundle)
      deploy_require_value "$1" "$#"
      bundle="$2"; shift 2 ;;
    --service-user)
      deploy_require_value "$1" "$#"
      service_user="$2"; shift 2 ;;
    --env-file)
      deploy_require_value "$1" "$#"
      env_file="$2"; shift 2 ;;
    --version)
      deploy_require_value "$1" "$#"
      version="$2"; shift 2 ;;
    --source-commit)
      deploy_require_value "$1" "$#"
      source_commit="$2"; shift 2 ;;
    --age-recipient-file)
      deploy_require_value "$1" "$#"
      age_recipient_file="$2"; shift 2 ;;
    --health-url)
      deploy_require_value "$1" "$#"
      health_url="$2"; shift 2 ;;
    --minimum-free-gib)
      deploy_require_value "$1" "$#"
      minimum_free_gib="$2"; shift 2 ;;
    --allow-unencrypted-backup) allow_unencrypted_backup='yes'; shift ;;
    -h|--help) usage; exit 0 ;;
    *) deploy_die "unknown argument: $1" ;;
  esac
done

if [[ -z "$bundle" || -z "$service_user" || -z "$env_file" || -z "$version" || -z "$source_commit" ]]; then
  usage >&2
  exit 2
fi
if ! deploy_validate_semver "$version"; then
  deploy_die 'version must be SemVer core MAJOR.MINOR.PATCH'
fi
if [[ ! "$source_commit" =~ ^[0-9a-f]{40}$ ]]; then
  deploy_die 'source commit must be 40 lowercase hexadecimal characters'
fi
if ! deploy_validate_positive_number "$minimum_free_gib"; then
  deploy_die 'minimum free GiB must be a positive number'
fi
if [[ -n "$health_url" && ! "$health_url" =~ ^https?://[^[:space:]]+$ ]]; then
  deploy_die 'health URL must start with http:// or https:// and contain no whitespace'
fi
if [[ "$allow_unencrypted_backup" == 'no' && -z "$age_recipient_file" ]]; then
  deploy_die 'stable installation requires --age-recipient-file'
fi
service_group="$(deploy_service_identity "$service_user")" || deploy_die "service user does not exist or has no primary group: $service_user"
if [[ ! "$service_user" =~ ^[A-Za-z0-9_.-]+$ || ! "$service_group" =~ ^[A-Za-z0-9_.-]+$ ]]; then
  deploy_die 'service user and group names must contain only letters, digits, dot, underscore or hyphen'
fi
if [[ -n "${SUDO_USER:-}" && "$service_user" == "$SUDO_USER" ]]; then
  deploy_die 'service user must not be the invoking development user'
fi
identity_status=0
deploy_service_is_privileged "$service_user" "$service_group" || identity_status=$?
case "$identity_status" in
  0) deploy_die 'service user must not be root or have supplementary groups' ;;
  1) ;;
  2) deploy_die 'service identity lookup failed; refusing to assume it is unprivileged' ;;
  *) deploy_die "unexpected service identity status: $identity_status" ;;
esac
if ! deploy_service_group_is_dedicated "$service_user" "$service_group"; then
  deploy_die 'service group must be dedicated, non-shared, and must not be staff, wheel or admin'
fi
if [[ ! -d "$bundle" ]]; then
  deploy_die "bundle directory is missing: $bundle"
fi
if [[ ! -x "$bundle/bin/kshift-server" || ! -x "$bundle/bin/kshift-ops" || ! -x "$bundle/bin/kshift-server-run" || ! -x "$bundle/bin/kshift-ops-run" ]]; then
  deploy_die 'bundle must contain executable bin/kshift-server, bin/kshift-ops, bin/kshift-server-run and bin/kshift-ops-run'
fi
if ! deploy_validate_secure_input_file "$env_file" 'environment'; then
  deploy_die 'environment file must be a regular non-symlink file with mode 0400 or 0600'
fi
if [[ -n "$age_recipient_file" ]] && ! deploy_validate_regular_file "$age_recipient_file" 'age recipient'; then
  deploy_die 'age recipient file must be a regular non-symlink file'
fi

if [[ $EUID -ne 0 ]]; then
  echo 'install.sh must run as root' >&2
  exit 2
fi
[[ "$(uname -s)" == 'Darwin' ]] || deploy_die 'system LaunchDaemon installation requires macOS'
for command in install rsync plutil launchctl ps python3 newsyslog dscl sudo lsof; do
  command -v "$command" >/dev/null 2>&1 || deploy_die "missing required command: $command"
done
[[ -x /usr/bin/python3 && -x /usr/bin/sudo && -x /usr/bin/env ]] \
  || deploy_die 'required absolute root-safe tools are missing: /usr/bin/python3, /usr/bin/sudo or /usr/bin/env'

home='/Library/Application Support/Kshift'
log_dir='/Library/Logs/Kshift'
backup_dir="$home/backups"
target=''
label_root='com.wyz541.kshift'
plist_root='/Library/LaunchDaemons'
if [[ -d "$script_dir/../ops/launchd" ]]; then
  template_dir="$script_dir/../ops/launchd"
  newsyslog_template="$script_dir/../ops/newsyslog/com.wyz541.kshift.conf"
else
  template_dir="$script_dir/../launchd"
  newsyslog_template="$script_dir/../newsyslog/com.wyz541.kshift.conf"
fi
[[ -d "$template_dir" && -f "$newsyslog_template" ]] \
  || deploy_die 'deployment templates are missing from the release bundle'

stage_root="$(mktemp -d "${TMPDIR:-/tmp}/kshift-deploy-stage.XXXXXX")" || deploy_die 'cannot create deployment staging directory'
tool_root="$(mktemp -d "${TMPDIR:-/tmp}/kshift-deploy-tools.XXXXXX")" || deploy_die 'cannot create deployment tool directory'
chmod 700 "$stage_root"
chmod 755 "$tool_root"
install -o root -g wheel -m 0755 "$script_dir/env_file.py" "$tool_root/env_file.py"
install -o root -g wheel -m 0755 "$script_dir/acl.py" "$tool_root/acl.py"
install -o root -g wheel -m 0755 "$script_dir/render_config.py" "$tool_root/render_config.py"
install -o root -g wheel -m 0755 "$script_dir/transaction.py" "$tool_root/transaction.py"
install -o root -g wheel -m 0755 "$script_dir/log_files.py" "$tool_root/log_files.py"
staged_env="$stage_root/kshift.env"
/usr/bin/python3 "$tool_root/env_file.py" stage --source "$env_file" --output "$staged_env" \
  || deploy_die 'cannot stage the environment file safely'
/usr/bin/python3 "$tool_root/env_file.py" validate \
  --file "$staged_env" \
  --require-parent-owner \
  --require KSHIFT_DATABASE_URL \
  --require KSHIFT_BACKUP_DATABASE_URL \
  --require KSHIFT_AUTH_FILE || deploy_die 'staged environment file failed strict validation'

target="$home/versions/$version"
old_plist_dir="$stage_root/old-plists"
old_env="$stage_root/old-env"
old_age="$stage_root/old-age"
old_newsyslog="$stage_root/old-newsyslog.conf"
old_current=''
transaction_active='no'
current_changed='no'
env_installed='no'
plists_installed='no'
newsyslog_installed='no'
services_bootstrapped='no'
cleanup() {
  local rc=$?
  local preserve_recovery_materials='no'
  if [[ "$transaction_active" == 'yes' ]]; then
    local -a recovery_state=()
    [[ "$current_changed" == 'yes' ]] && recovery_state+=(current_changed)
    [[ "$env_installed" == 'yes' ]] && recovery_state+=(env_installed)
    [[ "$plists_installed" == 'yes' ]] && recovery_state+=(plists_installed)
    [[ "$newsyslog_installed" == 'yes' ]] && recovery_state+=(newsyslog_installed)
    [[ "$services_bootstrapped" == 'yes' ]] && recovery_state+=(services_bootstrapped)
    local recovery_csv
    recovery_csv="$(IFS=,; print -r -- "${recovery_state[*]}")"
    local -a recovery_args=(
      restore
      --home "$home"
      --plist-root "$plist_root"
      --old-plist-dir "$old_plist_dir"
      --old-current "$old_current"
      --old-env "$old_env"
      --old-age "$old_age"
      --old-newsyslog "$old_newsyslog"
      --newsyslog /etc/newsyslog.d/com.wyz541.kshift.conf
      --target "$target"
      --launchctl /bin/launchctl
      --state "$recovery_csv"
      --original-exit-status "$rc"
    )
    [[ -n "$age_recipient_file" ]] && recovery_args+=(--new-age-provided)
    for label in "$label_root.server" "$label_root.backup-4h" "$label_root.backup-weekly" "$label_root.backup-monthly" "$label_root.health"; do
      recovery_args+=(--label "$label")
    done
    if ! /usr/bin/python3 "$tool_root/transaction.py" "${recovery_args[@]}"; then
      rc=70
      preserve_recovery_materials='yes'
    fi
  fi
  if [[ "$preserve_recovery_materials" == 'yes' ]]; then
    printf 'partial-install recovery materials preserved: stage_root=%s tool_root=%s original_exit_status=%s\n' \
      "$stage_root" "$tool_root" "$rc" >&2
  else
    rm -rf "$stage_root" "$tool_root" >/dev/null 2>&1 || true
  fi
  exit "$rc"
}
trap cleanup EXIT

if [[ -e "$target" ]]; then
  deploy_die "version already installed: $version"
fi
if [[ -e "$home/current" || -L "$home/current" ]]; then
  old_current="$(deploy_snapshot_current "$home")" || deploy_die 'current version is not a safe symlink'
fi
mkdir -p "$old_plist_dir"
chmod 700 "$old_plist_dir"
for label in "$label_root.server" "$label_root.backup-4h" "$label_root.backup-weekly" "$label_root.backup-monthly" "$label_root.health"; do
  if [[ -f "$plist_root/$label.plist" ]]; then
    cp -p "$plist_root/$label.plist" "$old_plist_dir/$label.plist"
  fi
done
if [[ -f "$home/etc/kshift.env" ]]; then
  cp -p "$home/etc/kshift.env" "$old_env"
fi
if [[ -f "$home/etc/age-recipient.txt" ]]; then
  cp -p "$home/etc/age-recipient.txt" "$old_age"
fi
if [[ -f /etc/newsyslog.d/com.wyz541.kshift.conf ]]; then
  cp -p /etc/newsyslog.d/com.wyz541.kshift.conf "$old_newsyslog"
fi

transaction_active='yes'
install -d -o "$service_user" -g "$service_group" -m 0750 "$home" "$backup_dir"
install -d -o root -g "$service_group" -m 0750 "$log_dir"
chown "root:$service_group" "$log_dir"
chmod 0750 "$log_dir"
install -d -o root -g wheel -m 0755 "$home/versions" "$home/etc" "$plist_root"
install -d -o "$service_user" -g "$service_group" -m 0750 "$target"
rsync -a "$bundle/" "$target/"
chown -R "$service_user:$service_group" "$target"
env_installed='yes'
install -o "$service_user" -g "$service_group" -m 0600 "$staged_env" "$home/etc/kshift.env"
age_recipient=''
if [[ -n "$age_recipient_file" ]]; then
  install -o "$service_user" -g "$service_group" -m 0600 "$age_recipient_file" "$home/etc/age-recipient.txt"
  age_recipient="$home/etc/age-recipient.txt"
fi
/usr/bin/python3 "$tool_root/env_file.py" validate \
  --file "$home/etc/kshift.env" \
  --require-parent-owner \
  --require KSHIFT_DATABASE_URL \
  --require KSHIFT_BACKUP_DATABASE_URL \
  --require KSHIFT_AUTH_FILE || deploy_die 'installed environment file failed strict validation'
/usr/bin/python3 "$tool_root/log_files.py" prepare \
  --directory "$log_dir" \
  --owner "$service_user" \
  --group "$service_group" \
  --require-root-owner || deploy_die 'cannot prepare protected log files'

render_root="$tool_root/render"
render_args=(
  plists
  --template-dir "$template_dir"
  --output-dir "$render_root/launchd"
  --home "$home"
  --log-dir "$log_dir"
  --backup-dir "$backup_dir"
  --service-user "$service_user"
  --service-group "$service_group"
  --age-recipient-file "$age_recipient"
  --source-commit "$source_commit"
  --minimum-free-gib "$minimum_free_gib"
)
if [[ "$allow_unencrypted_backup" == 'yes' ]]; then
  render_args+=(--allow-unencrypted-backup)
  echo 'warning: scheduled backups are configured without encryption' >&2
fi
/usr/bin/python3 "$tool_root/render_config.py" "${render_args[@]}" >/dev/null || deploy_die 'cannot render launchd plists'
for rendered in "$render_root/launchd/"*.plist; do
  plutil -lint "$rendered" >/dev/null || deploy_die "invalid rendered plist: $rendered"
done
/usr/bin/python3 "$tool_root/render_config.py" newsyslog \
  --template "$newsyslog_template" \
  --output "$render_root/newsyslog.conf" \
  --service-user "$service_user" \
  --service-group "$service_group" >/dev/null || deploy_die 'cannot render newsyslog config'
deploy_validate_newsyslog_config "$render_root/newsyslog.conf" || deploy_die 'newsyslog rejected the rendered config'

plists_installed='yes'
for rendered in "$render_root/launchd/"*.plist; do
  install -o root -g wheel -m 0644 "$rendered" "$plist_root/$(basename "$rendered")"
done
install -d -o root -g wheel -m 0755 '/etc/newsyslog.d'
newsyslog_installed='yes'
install -o root -g wheel -m 0644 "$render_root/newsyslog.conf" /etc/newsyslog.d/com.wyz541.kshift.conf

current_changed='yes'
deploy_activate_current "$home" "versions/$version" || deploy_die 'cannot activate installed version'
services_bootstrapped='yes'
for label in "$label_root.server" "$label_root.backup-4h" "$label_root.backup-weekly" "$label_root.backup-monthly" "$label_root.health"; do
  if launchctl print "system/$label" >/dev/null 2>&1; then
    launchctl bootout "system/$label" || deploy_die "cannot unload existing LaunchDaemon: $label"
  fi
  launchctl bootstrap system "$plist_root/$label.plist" || deploy_die "cannot bootstrap LaunchDaemon: $label"
done

server_pid="$(deploy_wait_for_launchd_owner "$label_root.server" "$service_user" 30)" \
  || deploy_die 'server LaunchDaemon did not start under the service user'
deploy_run_health_checks \
  "$tool_root" \
  "$home/etc/kshift.env" \
  "$service_user" \
  "$home/current/bin/kshift-ops" \
  "$home/current/bin/kshift-server" \
  "$home" \
  "$minimum_free_gib" \
  "$health_url" \
  "$server_pid" || deploy_die 'post-install health checks failed'

transaction_active='no'
printf 'Kshift installed at %s and healthy under %s:%s\n' "$version" "$service_user" "$service_group"
