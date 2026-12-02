#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

fail() {
  echo "Platform boundary check failed: $1" >&2
  exit 1
}

for file in $(find Sources/KshiftCore Sources/KshiftPresentation Sources/KshiftFFI Sources/KshiftUI -name '*.swift' -type f); do
  for framework in AppKit UIKit Network FoundationNetworking GRPC NIO PostgresNIO SQLKit SwiftProtobuf; do
    if grep -q "import ${framework}" "$file"; then
      fail "$file imports $framework"
    fi
  done
done

for file in $(find Sources Apps -name '*.swift' -type f); do
  if ! grep -q '#if os(' "$file"; then
    continue
  fi

  case "$file" in
    Apps/*|Sources/KshiftAppKitAdapter/*|Sources/KshiftUIKitAdapter/*)
      ;;
    *)
      fail "#if os is not allowed in $file"
      ;;
  esac
done

[[ -f Apps/KshiftMacOS/KshiftMacOSApp.swift ]] || fail "macOS app entry is missing"
[[ -f Apps/KshiftIOS/KshiftIOSApp.swift ]] || fail "iOS app entry is missing"
[[ -f Sources/KshiftUI/KshiftRootView.swift ]] || fail "shared day-plan root view is missing"
if grep -R -n "KshiftDayPlanFeatureView" Apps Sources >/dev/null 2>&1; then
  fail "parallel day-plan UI is forbidden by ADR-0009"
fi

python3 scripts/check_ui_capability_boundaries.py
python3 scripts/check_platform_capabilities.py --today "$(date -u +%F)"

echo "Platform boundary check passed."
