#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
source "$root/deploy/lib.sh"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/kshift-deploy-lib.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

deploy_validate_semver '1.2.3'
! deploy_validate_semver '01.2.3'
! deploy_validate_semver '1.2'
deploy_validate_positive_number '10'
deploy_validate_positive_number '0.5'
! deploy_validate_positive_number '0'
! deploy_validate_positive_number 'nan'

mkdir -p "$scratch/home/versions/1.0.0" "$scratch/home/versions/2.0.0"
ln -s 'versions/1.0.0' "$scratch/home/current"
[[ "$(deploy_snapshot_current "$scratch/home")" == 'versions/1.0.0' ]]
deploy_activate_current "$scratch/home" 'versions/2.0.0'
[[ "$(deploy_snapshot_current "$scratch/home")" == 'versions/2.0.0' ]]
deploy_activate_current "$scratch/home" 'versions/1.0.0'
[[ "$(deploy_snapshot_current "$scratch/home")" == 'versions/1.0.0' ]]

env_file="$scratch/kshift.env"
printf '%s\n' 'KSHIFT_DATABASE_URL=postgresql://db/kshift' > "$env_file"
chmod 600 "$env_file"
deploy_validate_secure_input_file "$env_file" environment
chmod 640 "$env_file"
! deploy_validate_secure_input_file "$env_file" environment
chmod 600 "$env_file"
ln -s "$env_file" "$scratch/kshift-link.env"
! deploy_validate_secure_input_file "$scratch/kshift-link.env" environment
deploy_validate_regular_file "$env_file" age-recipient
! deploy_validate_regular_file "$scratch/kshift-link.env" age-recipient

mkdir -p "$scratch/bin"
cat > "$scratch/bin/launchctl" <<'STUB'
#!/bin/sh
printf '%s\n' '    pid = 4321'
STUB
cat > "$scratch/bin/ps" <<'STUB'
#!/bin/sh
printf '%s\n' 'other-user'
STUB
chmod 755 "$scratch/bin/launchctl" "$scratch/bin/ps"
! PATH="$scratch/bin:$PATH" deploy_wait_for_launchd_owner 'com.example.test' "$(id -un)" 1 >/dev/null
cat > "$scratch/bin/launchctl" <<'STUB'
#!/bin/sh
exit 0
STUB
chmod 755 "$scratch/bin/launchctl"
! PATH="$scratch/bin:$PATH" deploy_wait_for_launchd_owner 'com.example.test' "$(id -un)" 1 >/dev/null
cat > "$scratch/bin/launchctl" <<'STUB'
#!/bin/sh
printf '%s\n' '    pid = 4321'
STUB
chmod 755 "$scratch/bin/launchctl"
cat > "$scratch/bin/ps" <<STUB
#!/bin/sh
printf '%s\\n' '$(id -un)'
STUB
chmod 755 "$scratch/bin/ps"
[[ "$(PATH="$scratch/bin:$PATH" deploy_wait_for_launchd_owner 'com.example.test' "$(id -un)" 1)" == '4321' ]]

cat > "$scratch/membership" <<EOF
$(id -un)
EOF
cat > "$scratch/bin/dscl" <<STUB
#!/bin/sh
case "\$*" in
  *'-read /Groups/svc-group PrimaryGroupID'*) printf 'PrimaryGroupID: %s\n' '$(id -g)' ;;
  *'-list /Users PrimaryGroupID'*) printf '%s %s\n' '$(id -un)' '$(id -g)' ;;
  *'GroupMembership'*) printf 'GroupMembership: '; cat '$scratch/membership' ;;
  *) exit 1 ;;
esac
STUB
chmod 755 "$scratch/bin/dscl"
deploy_service_group_is_dedicated "$(id -un)" svc-group "$scratch/bin/dscl"
printf '%s %s\n' "$(id -un)" other-user > "$scratch/membership"
! deploy_service_group_is_dedicated "$(id -un)" svc-group "$scratch/bin/dscl"
! deploy_service_group_is_dedicated "$(id -un)" staff
cat > "$scratch/bin/dscl-fail" <<'STUB'
#!/bin/sh
exit 1
STUB
chmod 755 "$scratch/bin/dscl-fail"
! deploy_service_group_is_dedicated "$(id -un)" svc-group "$scratch/bin/dscl-fail"

cat > "$scratch/bin/id-fake" <<'STUB'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' '501'
else
  printf '%s\n' 'svc-group staff'
fi
STUB
chmod 755 "$scratch/bin/id-fake"
set +e
deploy_service_is_privileged svc-test svc-group "$scratch/bin/id-fake"; rc=$?
set -e
[[ "$rc" == '0' ]]

cat > "$scratch/bin/id-extra" <<'STUB'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' '501'
else
  printf '%s\n' 'svc-group extra-group'
fi
STUB
chmod 755 "$scratch/bin/id-extra"
set +e
deploy_service_is_privileged svc-test svc-group "$scratch/bin/id-extra"; rc=$?
set -e
[[ "$rc" == '0' ]]

cat > "$scratch/bin/id-primary" <<'STUB'
#!/bin/sh
if [ "$1" = "-u" ]; then
  printf '%s\n' '501'
else
  printf '%s\n' 'svc-group'
fi
STUB
chmod 755 "$scratch/bin/id-primary"
set +e
deploy_service_is_privileged svc-test svc-group "$scratch/bin/id-primary"; rc=$?
set -e
[[ "$rc" == '1' ]]

cat > "$scratch/bin/id-fail" <<'STUB'
#!/bin/sh
exit 1
STUB
chmod 755 "$scratch/bin/id-fail"
set +e
deploy_service_is_privileged svc-test svc-group "$scratch/bin/id-fail"; rc=$?
set -e
[[ "$rc" == '2' ]]

cat > "$scratch/bin/newsyslog" <<'STUB'
#!/bin/sh
[ -e "${KSHIFT_NEWSYSLOG_MARKER:-/nonexistent}" ]
STUB
chmod 755 "$scratch/bin/newsyslog"
newsyslog_config="$scratch/newsyslog.conf"
printf '%s\n' 'fixture' > "$newsyslog_config"
! deploy_validate_newsyslog_config "$newsyslog_config" "$scratch/bin/newsyslog"
export KSHIFT_NEWSYSLOG_MARKER="$scratch/newsyslog.ok"
touch "$KSHIFT_NEWSYSLOG_MARKER"
deploy_validate_newsyslog_config "$newsyslog_config" "$scratch/bin/newsyslog"

if [[ "$(uname -s)" == 'Darwin' ]]; then
  mkdir -p "$scratch/logs"
  service_user="$(id -un)"
  service_group="$(id -gn)"
  /usr/bin/python3 "$root/deploy/log_files.py" prepare \
    --directory "$scratch/logs" --owner "$service_user" --group "$service_group"
  [[ "$(find "$scratch/logs" -type f | wc -l | tr -d ' ')" == '10' ]]
  for log_file in "$scratch"/logs/*.log; do
    [[ "$(deploy_file_mode "$log_file")" == '640' ]]
  done
  rm -f "$scratch/logs/server.log"
  ln -s "$scratch/missing-target" "$scratch/logs/server.log"
  ! /usr/bin/python3 "$root/deploy/log_files.py" prepare \
    --directory "$scratch/logs" --owner "$service_user" --group "$service_group"
fi

echo 'deploy lib checks passed'
