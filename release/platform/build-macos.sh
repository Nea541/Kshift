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
scheme="${KSHIFT_MACOS_SCHEME:-Kshift-macOS}"
identity="${MACOS_SIGN_IDENTITY:--}"
if [[ -n "${KSHIFT_MACOS_DERIVED_DATA:-}" ]]; then
  build_root="$KSHIFT_MACOS_DERIVED_DATA"
  mkdir -p "$build_root"
else
  build_root="$(mktemp -d "$TMPDIR/kshift-macos-build.XXXXXX")"
  trap 'rm -rf "$build_root"' EXIT
fi

cd "$root"
if [[ ! -d "$project" ]]; then
  if [[ -f "$root/project.yml" ]] && command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate --spec "$root/project.yml"
  else
    echo "Xcode project is missing: $project (install xcodegen or set KSHIFT_XCODE_PROJECT)" >&2
    exit 2
  fi
fi

signing_args=(CODE_SIGN_IDENTITY="$identity")
deployment_target="${KSHIFT_MACOS_DEPLOYMENT_TARGET:-26.0}"
export MACOSX_DEPLOYMENT_TARGET="$deployment_target"
xcode_cache_args=()
if [[ "${KSHIFT_XCODE_CACHING:-1}" == "1" ]]; then
  cas_path="${KSHIFT_MACOS_CAS_PATH:-$build_root/CompilationCache}"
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
if [[ "${KSHIFT_MACOS_PARALLEL_FFI:-1}" == "1" ]]; then
  (
    ffi_rc=0
    "$root/scripts/build-ffi.sh" macos >"$ffi_log" 2>&1 || ffi_rc=$?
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

build_status=0
xcodebuild \
  -project "$project" \
  -scheme "$scheme" \
  -configuration Release \
  -derivedDataPath "$build_root/DerivedData" \
  -destination 'platform=macOS' \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=YES \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$version" \
  MACOSX_DEPLOYMENT_TARGET="$deployment_target" \
  "${xcode_cache_args[@]}" \
  "${signing_args[@]}" \
  build || build_status=$?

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

app="$(find "$build_root/DerivedData/Build/Products/Release" -maxdepth 1 -type d -name 'Kshift-macOS.app' -print -quit)"
if [[ -z "$app" ]]; then
  app="$(find "$build_root/DerivedData/Build/Products/Release" -maxdepth 1 -type d -name 'Kshift.app' -print -quit)"
fi
if [[ -z "$app" || ! -d "$app" ]]; then
  echo 'macOS application was not produced' >&2
  exit 2
fi
if [[ "$identity" == '-' ]]; then
  echo 'signing macOS application ad-hoc'
  codesign --force --deep --sign - "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"

mkdir -p "$output_dir"
dmg="$output_dir/kshift-$version-macos-arm64.dmg"
image_tmp="$build_root/package-$$.dmg"
# Avoid Spotlight contention while the temporary volume is being populated.
# Keep hdiutil diagnostics visible and never publish a partial image.
for attempt in 1 2 3; do
  echo "Creating macOS disk image (attempt $attempt/3)"
  if hdiutil create -fs HFS+ -nospotlight -volname Kshift -srcfolder "$app" -ov -format UDZO "$image_tmp"; then
    break
  else
    result=$?
    rm -f -- "$image_tmp"
    if (( attempt == 3 )); then exit "$result"; fi
    sleep $((attempt * 2))
  fi
done
hdiutil verify "$image_tmp"
mv "$image_tmp" "$dmg"
zip="$output_dir/kshift-$version-macos-arm64.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
shasum -a 256 "$dmg" "$zip" > "$output_dir/macos-sha256.txt"
printf '%s\n' "$dmg" "$zip"
