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
cat > "$scratch/bin/ps" <<STUB
#!/bin/sh
printf '%s\\n' '$(id -un)'
STUB
chmod 755 "$scratch/bin/ps"
[[ "$(PATH="$scratch/bin:$PATH" deploy_wait_for_launchd_owner 'com.example.test' "$(id -un)" 1)" == '4321' ]]

if [[ "$(uname -s)" == 'Darwin' ]]; then
  mkdir -p "$scratch/logs"
  service_user="$(id -un)"
  service_group="$(id -gn)"
  deploy_precreate_log_files "$scratch/logs" "$service_user" "$service_group"
  [[ "$(find "$scratch/logs" -type f | wc -l | tr -d ' ')" == '10' ]]
  for log_file in "$scratch"/logs/*.log; do
    [[ "$(deploy_file_mode "$log_file")" == '640' ]]
  done
  rm -f "$scratch/logs/server.log"
  ln -s "$scratch/missing-target" "$scratch/logs/server.log"
  ! deploy_precreate_log_files "$scratch/logs" "$service_user" "$service_group"
fi

echo 'deploy lib checks passed'
