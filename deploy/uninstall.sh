#!/bin/zsh
set -euo pipefail
PATH='/usr/bin:/bin:/usr/sbin:/sbin'
export PATH

script_dir="$(cd "$(dirname "$0")" && pwd)"
source "$script_dir/lib.sh"

confirm='no'
purge_data='no'
while [[ $# -gt 0 ]]; do
  case "$1" in
    --confirm) confirm='yes'; shift ;;
    --purge-data) purge_data='yes'; shift ;;
    -h|--help)
      printf '%s\n' 'Usage: sudo deploy/uninstall.sh --confirm [--purge-data]'
      exit 0
      ;;
    *) deploy_die "unknown argument: $1" ;;
  esac
done
if [[ "$confirm" != 'yes' ]]; then
  echo 'uninstall requires --confirm' >&2
  exit 2
fi
if [[ $EUID -ne 0 ]]; then
  echo 'uninstall.sh must run as root' >&2
  exit 2
fi
[[ "$(uname -s)" == 'Darwin' ]] || deploy_die 'system LaunchDaemon uninstall requires macOS'

plist_root='/Library/LaunchDaemons'
for label in \
  com.wyz541.kshift.health \
  com.wyz541.kshift.backup-monthly \
  com.wyz541.kshift.backup-weekly \
  com.wyz541.kshift.backup-4h \
  com.wyz541.kshift.server; do
  if launchctl print "system/$label" >/dev/null 2>&1; then
    launchctl bootout "system/$label" || deploy_die "cannot unload LaunchDaemon: $label"
  fi
  rm -f "$plist_root/$label.plist"
done
rm -f /etc/newsyslog.d/com.wyz541.kshift.conf

if [[ "$purge_data" == 'yes' ]]; then
  echo 'Purging installed versions, backups and logs. Databases and the service account are preserved.' >&2
  rm -rf '/Library/Application Support/Kshift' '/Library/Logs/Kshift'
else
  echo 'Service removed. Data, backups and logs were preserved.'
fi
