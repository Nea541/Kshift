#!/bin/zsh
set -euo pipefail
PATH='/usr/bin:/bin:/usr/sbin:/sbin'
export PATH

script_dir="$(cd "$(dirname "$0")" && pwd)"
source "$script_dir/lib.sh"

version=''
allow_schema_compatibility='no'
health_url=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      deploy_require_value "$1" "$#"
      version="$2"; shift 2 ;;
    --health-url)
      deploy_require_value "$1" "$#"
      health_url="$2"; shift 2 ;;
    --allow-schema-compatibility) allow_schema_compatibility='yes'; shift ;;
    -h|--help)
      printf '%s\n' 'Usage: sudo deploy/rollback.sh --version VERSION [--health-url URL] [--allow-schema-compatibility]'
      exit 0
      ;;
    *) deploy_die "unknown argument: $1" ;;
  esac
done
if [[ -z "$version" ]]; then
  echo '--version is required' >&2
  exit 2
fi
if ! deploy_validate_semver "$version"; then
  deploy_die 'version must be SemVer core MAJOR.MINOR.PATCH'
fi
if [[ -n "$health_url" && ! "$health_url" =~ ^https?://[^[:space:]]+$ ]]; then
  deploy_die 'health URL must start with http:// or https:// and contain no whitespace'
fi
if [[ "$allow_schema_compatibility" != 'yes' ]]; then
  echo 'Schema compatibility must be confirmed with --allow-schema-compatibility.' >&2
  echo 'For an incompatible migration, restore the pre-migration backup instead.' >&2
  exit 2
fi
if [[ $EUID -ne 0 ]]; then
  echo 'rollback.sh must run as root' >&2
  exit 2
fi
[[ "$(uname -s)" == 'Darwin' ]] || deploy_die 'system LaunchDaemon rollback requires macOS'
for command in launchctl ps python3 sudo lsof; do
  command -v "$command" >/dev/null 2>&1 || deploy_die "missing required command: $command"
done
[[ -x /usr/bin/python3 && -x /usr/bin/sudo && -x /usr/bin/env ]] \
  || deploy_die 'required absolute root-safe tools are missing: /usr/bin/python3, /usr/bin/sudo or /usr/bin/env'

home='/Library/Application Support/Kshift'
target="$home/versions/$version"
label='com.wyz541.kshift.server'
plist="/Library/LaunchDaemons/$label.plist"
if [[ ! -d "$target" ]]; then
  deploy_die "installed version not found: $version"
fi
old_target="$(deploy_snapshot_current "$home")" || deploy_die 'current version symlink is missing'
service_user="$(/usr/libexec/PlistBuddy -c 'Print :UserName' "$plist" 2>/dev/null)" \
  || deploy_die 'cannot read service user from server LaunchDaemon plist'
[[ -n "$service_user" ]] || deploy_die 'server LaunchDaemon plist has no service user'

tool_root="$(mktemp -d "${TMPDIR:-/tmp}/kshift-rollback-tools.XXXXXX")" || deploy_die 'cannot create rollback tool directory'
chmod 755 "$tool_root"
install -o root -g wheel -m 0755 "$script_dir/env_file.py" "$tool_root/env_file.py"
install -o root -g wheel -m 0755 "$script_dir/acl.py" "$tool_root/acl.py"
cleanup() {
  local rc=$?
  rm -rf "$tool_root" >/dev/null 2>&1 || true
  exit "$rc"
}
trap cleanup EXIT

restore_previous() {
  deploy_activate_current "$home" "$old_target" || return 1
  launchctl kickstart -k "system/$label" || return 1
  deploy_wait_for_launchd_owner "$label" "$service_user" 30
}

deploy_activate_current "$home" "versions/$version" || deploy_die 'cannot switch current version'
if ! launchctl kickstart -k "system/$label"; then
  old_pid="$(restore_previous)" || deploy_die_status 71 'rollback-failed: new version did not start and restoring the previous version failed'
  deploy_run_health_checks \
    "$tool_root" "$home/etc/kshift.env" "$service_user" \
    "$home/current/bin/kshift-ops" "$home/current/bin/kshift-server" "$home" 10 "$health_url" "$old_pid" \
    || deploy_die_status 71 'rollback-failed: new version did not start; previous version was restored but its health checks failed'
  deploy_die_status 1 'rollback-failed: new version did not start; previous version was restored and healthy'
fi
if ! new_pid="$(deploy_wait_for_launchd_owner "$label" "$service_user" 30)"; then
  old_pid="$(restore_previous)" || deploy_die_status 71 'rollback-failed: new version startup failed and restoring the previous version also failed'
  deploy_run_health_checks \
    "$tool_root" "$home/etc/kshift.env" "$service_user" \
    "$home/current/bin/kshift-ops" "$home/current/bin/kshift-server" "$home" 10 "$health_url" "$old_pid" \
    || deploy_die_status 71 'rollback-failed: new version startup failed; previous version was restored but its health checks failed'
  deploy_die_status 1 'rollback-failed: new version startup failed; previous version was restored and healthy'
fi
if ! deploy_run_health_checks \
  "$tool_root" "$home/etc/kshift.env" "$service_user" \
  "$home/current/bin/kshift-ops" "$home/current/bin/kshift-server" "$home" 10 "$health_url" "$new_pid"; then
  old_pid="$(restore_previous)" || deploy_die_status 71 'rollback-failed: new version health checks failed and restoring the previous version failed'
  deploy_run_health_checks \
    "$tool_root" "$home/etc/kshift.env" "$service_user" \
    "$home/current/bin/kshift-ops" "$home/current/bin/kshift-server" "$home" 10 "$health_url" "$old_pid" \
    || deploy_die_status 71 'rollback-failed: new version health checks failed; previous version was restored but its health checks failed'
  deploy_die_status 1 'rollback-failed: new version health checks failed; previous version was restored and healthy'
fi

printf 'Rolled back to %s; startup and health checks passed\n' "$version"
