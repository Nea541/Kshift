#!/bin/zsh
set -euo pipefail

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

restore_previous() {
  deploy_activate_current "$home" "$old_target" || return 1
  launchctl kickstart -k "system/$label" || return 1
  deploy_wait_for_launchd_owner "$label" "$service_user" 30 >/dev/null || return 1
}

deploy_activate_current "$home" "versions/$version" || deploy_die 'cannot switch current version'
if ! launchctl kickstart -k "system/$label"; then
  restore_previous || deploy_die "cannot restart server after switching to $version, and restoring the previous version also failed"
  deploy_die "cannot restart server after switching to $version; restored previous version"
fi
if ! deploy_wait_for_launchd_owner "$label" "$service_user" 30 >/dev/null; then
  restore_previous || deploy_die "server did not restart under $service_user, and restoring the previous version also failed"
  deploy_die "server did not restart under $service_user; restored previous version"
fi
if ! deploy_run_health_checks \
  "$script_dir" \
  "$home/etc/kshift.env" \
  "$home/current/bin/kshift-ops" \
  "$home/current/bin/kshift-server" \
  "$home" \
  10 \
  "$health_url"; then
  restore_previous || deploy_die "health checks failed after switching to $version, and restoring the previous version also failed"
  deploy_die "health checks failed after switching to $version; restored previous version"
fi

printf 'Rolled back to %s and health checks passed\n' "$version"
