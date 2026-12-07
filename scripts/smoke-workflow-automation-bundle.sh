#!/bin/zsh
set -euo pipefail

archive="${1:?usage: smoke-workflow-automation-bundle.sh <server-bundle.tar.gz>}"
[[ -f "$archive" ]] || {
  echo "archive not found" >&2
  exit 2
}
if [[ $EUID -eq 0 ]]; then
  echo 'bundle smoke must run as a non-root user' >&2
  exit 2
fi

scratch="$(mktemp -d "${TMPDIR:-/tmp}/kshift-automation-bundle.XXXXXX")"
cleanup() {
  rm -rf "$scratch"
}
trap cleanup EXIT

tar -xzf "$archive" -C "$scratch"
launcher="$scratch/libexec/workflow-automation-launcher"
executor="$scratch/libexec/kshift-workflow-automation"
acl_helper="$scratch/libexec/acl.py"
for file in "$launcher" "$executor" "$acl_helper"; do
  [[ -f "$file" ]] || {
    echo "bundle is missing trusted launcher asset" >&2
    exit 1
  }
done
[[ -x "$launcher" && -x "$executor" ]] || {
  echo 'bundle launcher assets are not executable' >&2
  exit 1
}
[[ "$(stat -f '%Lp' "$launcher" 2>/dev/null || stat -c '%a' "$launcher")" == '755' ]] || {
  echo 'bundle launcher mode is not 0755' >&2
  exit 1
}
[[ "$(stat -f '%Lp' "$acl_helper" 2>/dev/null || stat -c '%a' "$acl_helper")" == '644' ]] || {
  echo 'bundle ACL helper mode is not 0644' >&2
  exit 1
}
if [[ "$(uname -s)" == 'Darwin' ]]; then
  plutil -lint "$scratch/launchd/com.wyz541.kshift.workflow-automation.plist.example" >/dev/null
fi

set +e
env -i PATH='/usr/bin:/bin:/usr/sbin:/sbin' /usr/bin/python3 -I "$launcher" \
  --credential-root /nonexistent \
  --credential-file /nonexistent/workflow-automation.token \
  --service-user nobody \
  --service-group nogroup \
  --executable "$executor" \
  -- execute --journal /nonexistent/journal.json \
  >"$scratch/launcher.stdout" 2>"$scratch/launcher.stderr"
launcher_status=$?
set -e
[[ $launcher_status -eq 2 ]] || {
  echo "launcher did not fail closed in smoke: status=$launcher_status" >&2
  exit 1
}
grep -Fxq 'workflow-automation-launcher: root_required' "$scratch/launcher.stderr" || {
  echo 'launcher smoke did not return the expected root_required code' >&2
  exit 1
}

set +e
env -i PATH='/usr/bin:/bin:/usr/sbin:/sbin' "$executor" >"$scratch/executor.stdout" 2>"$scratch/executor.stderr"
executor_status=$?
set -e
[[ $executor_status -ne 0 ]] || {
  echo 'executor smoke unexpectedly succeeded without a launcher' >&2
  exit 1
}

echo 'workflow_automation_bundle_smoke=pass'
