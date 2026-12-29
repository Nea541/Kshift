#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
version="${KSHIFT_VERSION:?KSHIFT_VERSION is required}"
channel="${KSHIFT_CHANNEL:-preview}"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo 'version must be SemVer core MAJOR.MINOR.PATCH' >&2
  exit 2
fi
output_dir="${KSHIFT_OUTPUT_DIR:-$root/dist}"
project="${KSHIFT_XCODE_PROJECT:-$root/Kshift.xcodeproj}"
scheme="${KSHIFT_IOS_SCHEME:-Kshift-iOS}"
if [[ -n "${KSHIFT_IOS_DERIVED_DATA:-}" ]]; then
  build_root="$KSHIFT_IOS_DERIVED_DATA"
  mkdir -p "$build_root"
else
  build_root="$(mktemp -d "$TMPDIR/kshift-ios-build.XXXXXX")"
  trap 'rm -rf "$build_root"' EXIT
fi
mkdir -p "$output_dir"

cd "$root"
if [[ ! -d "$project" ]]; then
  if [[ -f "$root/project.yml" ]] && command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate --spec "$root/project.yml"
  else
    echo "Xcode project is missing: $project (install xcodegen or set KSHIFT_XCODE_PROJECT)" >&2
    exit 2
  fi
fi

deployment_target="${KSHIFT_IOS_DEPLOYMENT_TARGET:-26.0}"
export IPHONEOS_DEPLOYMENT_TARGET="$deployment_target"
xcode_cache_args=()
if [[ "${KSHIFT_XCODE_CACHING:-1}" == "1" ]]; then
  cas_path="${KSHIFT_IOS_CAS_PATH:-$build_root/CompilationCache}"
  mkdir -p "$cas_path"
  xcode_cache_args=(
    COMPILATION_CACHE_ENABLE_CACHING=YES
    COMPILATION_CACHE_CAS_PATH="$cas_path"
    COMPILATION_CACHE_KEEP_CAS_DIRECTORY=YES
  )
fi

ffi_pid=""
ffi_log="$build_root/rust-ffi.$$.log"
ffi_status_file="$build_root/rust-ffi.$$.status"
if [[ "${KSHIFT_IOS_PARALLEL_FFI:-1}" == "1" ]]; then
  (
    ffi_rc=0
    "$root/scripts/build-ffi.sh" ios-device >"$ffi_log" 2>&1 || ffi_rc=$?
    printf '%s\n' "$ffi_rc" > "$ffi_status_file.tmp"
    mv "$ffi_status_file.tmp" "$ffi_status_file"
    exit "$ffi_rc"
  ) &
  ffi_pid=$!
  export KSHIFT_FFI_PREBUILD_STATUS_FILE="$ffi_status_file"
  export KSHIFT_FFI_PREBUILD_PID="$ffi_pid"
else
  unset KSHIFT_FFI_PREBUILD_STATUS_FILE KSHIFT_FFI_PREBUILD_PID
fi

ipa="$output_dir/kshift-$version-ios-arm64.ipa"
build_status=0
if [[ "$channel" == 'preview' ]]; then
  xcodebuild \
    -project "$project" \
    -scheme "$scheme" \
    -configuration Release \
    -sdk iphoneos \
    -derivedDataPath "$build_root/DerivedData" \
    ARCHS=arm64 \
    ONLY_ACTIVE_ARCH=YES \
    IPHONEOS_DEPLOYMENT_TARGET="$deployment_target" \
    "${xcode_cache_args[@]}" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    build || build_status=$?
  if [[ "$build_status" -eq 0 ]]; then
    app="$(find "$build_root/DerivedData/Build/Products/Release-iphoneos" -maxdepth 1 -type d -name 'Kshift-iOS.app' -print -quit)"
    if [[ -z "$app" ]]; then
      app="$(find "$build_root/DerivedData/Build/Products/Release-iphoneos" -maxdepth 1 -type d -name 'Kshift.app' -print -quit)"
    fi
    if [[ -z "$app" || ! -d "$app" ]]; then
      echo 'iOS application was not produced' >&2
      exit 2
    fi
    payload="$build_root/Payload"
    mkdir -p "$payload"
    cp -R "$app" "$payload/$(basename "$app")"
    (cd "$build_root" && zip -qry "$ipa" Payload)
  fi
else
  team="${APPLE_TEAM_ID:?stable iOS build requires APPLE_TEAM_ID}"
  method="${KSHIFT_IOS_EXPORT_METHOD:-app-store-connect}"
  archive="$build_root/Kshift-iOS.xcarchive"
  export_dir="$build_root/export"
  xcodebuild \
    -project "$project" \
    -scheme "$scheme" \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$archive" \
    ARCHS=arm64 \
    ONLY_ACTIVE_ARCH=YES \
    IPHONEOS_DEPLOYMENT_TARGET="$deployment_target" \
    "${xcode_cache_args[@]}" \
    DEVELOPMENT_TEAM="$team" \
    CODE_SIGN_STYLE=Automatic \
    -allowProvisioningUpdates \
    archive || build_status=$?
  if [[ "$build_status" -eq 0 ]]; then
    cat > "$build_root/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>$method</string>
  <key>teamID</key>
  <string>$team</string>
  <key>signingStyle</key>
  <string>automatic</string>
  <key>stripSwiftSymbols</key>
  <true/>
  <key>uploadSymbols</key>
  <true/>
</dict>
</plist>
PLIST
    xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$build_root/ExportOptions.plist" -exportPath "$export_dir" -allowProvisioningUpdates || build_status=$?
  fi
  if [[ "$build_status" -eq 0 ]]; then
    exported="$(find "$export_dir" -maxdepth 1 -type f -name '*.ipa' -print -quit)"
    if [[ -z "$exported" ]]; then
      echo 'iOS export did not produce an IPA' >&2
      exit 2
    fi
    cp "$exported" "$ipa"
  fi
fi

ffi_status=0
if [[ -n "$ffi_pid" ]]; then
  wait "$ffi_pid" || ffi_status=$?
  if [[ "$ffi_status" -ne 0 ]]; then
    echo 'Rust FFI build failed:' >&2
    cat "$ffi_log" >&2
  fi
fi
if [[ "$build_status" -ne 0 ]]; then
  exit "$build_status"
fi
if [[ "$ffi_status" -ne 0 ]]; then
  exit "$ffi_status"
fi

unzip -tq "$ipa" >/dev/null
shasum -a 256 "$ipa" > "$ipa.sha256"
printf '%s\n' "$ipa"
