#!/bin/zsh

deploy_die() {
  printf '%s\n' "$*" >&2
  exit 2
}

deploy_require_value() {
  local option="$1"
  local remaining="$2"
  (( remaining >= 2 )) || deploy_die "missing value for $option"
}

deploy_validate_semver() {
  local value="$1"
  [[ "$value" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]
}

deploy_validate_positive_number() {
  local value="$1"
  [[ "$value" =~ ^([0-9]+([.][0-9]+)?|[.][0-9]+)$ ]] || return 1
  python3 - "$value" <<'PY'
import sys
try:
    value = float(sys.argv[1])
except ValueError:
    raise SystemExit(1)
raise SystemExit(0 if value > 0 else 1)
PY
}

deploy_file_mode() {
  if [[ "$(uname -s)" == 'Darwin' ]]; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}

deploy_validate_secure_input_file() {
  local file_path="$1"
  local label="$2"
  if [[ ! -f "$file_path" || -L "$file_path" ]]; then
    printf '%s file must be a regular non-symlink file: %s\n' "$label" "$file_path" >&2
    return 1
  fi
  local mode
  mode="$(deploy_file_mode "$file_path")" || return 1
  if [[ "$mode" != '400' && "$mode" != '600' ]]; then
    printf '%s file mode must be 0400 or 0600: %s\n' "$label" "$file_path" >&2
    return 1
  fi
}

deploy_validate_regular_file() {
  local file_path="$1"
  local label="$2"
  if [[ ! -f "$file_path" || -L "$file_path" ]]; then
    printf '%s file must be a regular non-symlink file: %s\n' "$label" "$file_path" >&2
    return 1
  fi
}

deploy_service_identity() {
  local user="$1"
  local id_bin='/usr/bin/id'
  [[ -x "$id_bin" ]] || return 1
  "$id_bin" "$user" >/dev/null 2>&1 || return 1
  local group
  group="$("$id_bin" -gn "$user" 2>/dev/null)" || return 1
  [[ -n "$group" ]] || return 1
  print -r -- "$group"
}

deploy_service_is_privileged() {
  local user="$1"
  local id_bin='/usr/bin/id'
  [[ -x "$id_bin" ]] || return 1
  [[ "$("$id_bin" -u "$user" 2>/dev/null)" != '0' ]] || return 0
  "$id_bin" -Gn "$user" 2>/dev/null | tr ' ' '\n' | grep -qx 'admin'
}

deploy_service_group_is_dedicated() {
  local user="$1"
  local group="$2"
  local dscl_bin="${3:-/usr/bin/dscl}"
  [[ -x "$dscl_bin" ]] || return 1
  case "$group" in
    staff|wheel|admin) return 1 ;;
  esac
  local gid primary membership member
  gid="$("$dscl_bin" . -read "/Groups/$group" PrimaryGroupID 2>/dev/null | awk '{print $2}')" || return 1
  [[ "$gid" =~ ^[0-9]+$ ]] || return 1
  primary="$("$dscl_bin" . -list /Users PrimaryGroupID 2>/dev/null | awk -v gid="$gid" '$2 == gid {print $1}')" || return 1
  [[ "$primary" == "$user" ]] || return 1
  membership="$("$dscl_bin" . -read "/Groups/$group" GroupMembership 2>/dev/null || true)"
  membership="$(print -r -- "$membership" | sed -n 's/^GroupMembership: *//p')"
  for member in ${(z)membership}; do
    [[ "$member" == "$user" ]] || return 1
  done
}

deploy_snapshot_current() {
  local home="$1"
  [[ -L "$home/current" ]] || return 1
  readlink "$home/current"
}

deploy_activate_current() {
  local home="$1"
  local target="$2"
  [[ -n "$target" ]] || return 1
  rm -f "$home/current.next"
  ln -s "$target" "$home/current.next" || return 1
  if [[ "$(uname -s)" == 'Darwin' ]]; then
    mv -fh "$home/current.next" "$home/current"
  else
    mv -fT "$home/current.next" "$home/current"
  fi
}

deploy_precreate_log_files() {
  local log_dir="$1"
  local service_user="$2"
  local service_group="$3"
  local names=(
    server.log server.error.log
    backup-4h.log backup-4h.error.log
    backup-weekly.log backup-weekly.error.log
    backup-monthly.log backup-monthly.error.log
    health.log health.error.log
  )
  local name log_path
  for name in "${names[@]}"; do
    log_path="$log_dir/$name"
    if [[ -L "$log_path" ]]; then
      printf 'refusing symbolic-link log path: %s\n' "$log_path" >&2
      return 1
    fi
    if [[ -e "$log_path" && ! -f "$log_path" ]]; then
      printf 'refusing non-regular log path: %s\n' "$log_path" >&2
      return 1
    fi
    if [[ ! -e "$log_path" ]]; then
      install -o "$service_user" -g "$service_group" -m 0640 /dev/null "$log_path" || return 1
    fi
    chown "$service_user:$service_group" "$log_path" || return 1
    chmod 0640 "$log_path" || return 1
  done
}

deploy_launchd_pid() {
  local label="$1"
  launchctl print "system/$label" 2>/dev/null |
    awk '/^[[:space:]]*pid = /{print $3; exit}' || true
}

deploy_validate_newsyslog_config() {
  local config="$1"
  local newsyslog_bin="${2:-/usr/sbin/newsyslog}"
  [[ -x "$newsyslog_bin" ]] || return 1
  "$newsyslog_bin" -N -f "$config"
}

deploy_wait_for_launchd_owner() {
  local label="$1"
  local expected_user="$2"
  local timeout_seconds="${3:-30}"
  local deadline=$((SECONDS + timeout_seconds))
  local pid actual_user
  while (( SECONDS < deadline )); do
    pid="$(deploy_launchd_pid "$label")"
    if [[ -n "$pid" ]]; then
      actual_user="$(ps -p "$pid" -o user= 2>/dev/null | tr -d '[:space:]')"
      if [[ "$actual_user" == "$expected_user" ]]; then
        print -r -- "$pid"
        return 0
      fi
      printf 'launchd process %s is owned by %s, expected %s\n' \
        "$pid" "${actual_user:-unknown}" "$expected_user" >&2
      return 1
    fi
    sleep 0.2
  done
  printf 'launchd service did not publish a PID: %s\n' "$label" >&2
  return 1
}

deploy_run_health_checks() {
  local deploy_dir="$1"
  local env_file="$2"
  local service_user="$3"
  local ops_bin="$4"
  local server_bin="$5"
  local disk_path="$6"
  local minimum_free_gib="$7"
  local health_url="$8"
  local expected_pid="$9"
  local -a health_command=(
    "$ops_bin" health
    --server-bin "$server_bin"
    --database-url-env KSHIFT_DATABASE_URL
    --disk-path "$disk_path"
    --minimum-free-gib "$minimum_free_gib"
  )
  if [[ -n "$health_url" ]]; then
    health_command+=(--http-url "$health_url")
  fi
  /usr/bin/sudo -n -u "$service_user" -- /usr/bin/env -i \
    PATH='/usr/bin:/bin:/usr/sbin:/sbin' \
    HOME="${HOME:-/var/empty}" \
    /usr/bin/python3 "$deploy_dir/env_file.py" exec \
    --file "$env_file" -- "${health_command[@]}" || return 1
  python3 "$deploy_dir/env_file.py" check-listener \
    --file "$env_file" --timeout 15 --pid "$expected_pid" >/dev/null || return 1
}
