#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
target_name="${1:-all}"
if [[ -z "${CARGO_HOME:-}" ]]; then
  export CARGO_HOME="$root/.build/cargo-home"
  mkdir -p "$CARGO_HOME"
  if [[ ! -e "$CARGO_HOME/registry" && -d "$HOME/.cargo/registry" ]]; then
    ln -s "$HOME/.cargo/registry" "$CARGO_HOME/registry"
  fi
fi
profile="${KSHIFT_RUST_PROFILE:-debug}"
profile_flag=()
offline_flag=()
if [[ "${KSHIFT_CARGO_OFFLINE:-0}" == "1" ]]; then
  offline_flag=(--offline)
fi
if [[ "$profile" == "release" ]]; then
  profile_flag=(--release)
fi

build_target() {
  local label="$1"
  local triple="$2"
  local source="$root/target/$triple/$profile/libkshift_ffi.a"
  local destination="$root/.build/ffi/$label"
  local host_copy="$root/target/$profile/libkshift_ffi.a"

  ./scripts/rust-toolchain.sh run cargo build -p kshift-ffi --target "$triple" --locked ${profile_flag[@]} ${offline_flag[@]}
  mkdir -p "$destination" "$(dirname "$host_copy")"
  cp "$source" "$destination/libkshift_ffi.a"
  cp "$source" "$host_copy"
  printf 'Built %s\n' "$destination/libkshift_ffi.a"
}

case "$target_name" in
  macos)
    prebuilt_artifact="$root/.build/ffi/macos/libkshift_ffi.a"
    ;;
  ios-simulator)
    prebuilt_artifact="$root/.build/ffi/ios-simulator/libkshift_ffi.a"
    ;;
  ios-device)
    prebuilt_artifact="$root/.build/ffi/ios-device/libkshift_ffi.a"
    ;;
  all)
    prebuilt_artifact=""
    ;;
  *)
    echo "Unknown target: $target_name" >&2
    echo "Expected macos, ios-simulator, ios-device, or all" >&2
    exit 2
    ;;
esac

if [[ -n "${KSHIFT_FFI_PREBUILD_STATUS_FILE:-}" ]]; then
  status_file="$KSHIFT_FFI_PREBUILD_STATUS_FILE"
  prebuild_pid="${KSHIFT_FFI_PREBUILD_PID:-}"
  while [[ ! -f "$status_file" ]]; do
    if [[ -n "$prebuild_pid" ]] && ! kill -0 "$prebuild_pid" 2>/dev/null; then
      echo "prebuilt Rust FFI process $prebuild_pid exited without reporting status" >&2
      exit 1
    fi
    sleep 0.2
  done
  ffi_status="$(cat "$status_file")"
  if [[ "$ffi_status" != "0" ]]; then
    echo "prebuilt Rust FFI failed with status $ffi_status" >&2
    exit 1
  fi
  if [[ -z "$prebuilt_artifact" || ! -s "$prebuilt_artifact" ]]; then
    echo "prebuilt Rust FFI artifact is missing for $target_name" >&2
    exit 1
  fi
  printf 'Using prebuilt Rust FFI: %s\n' "$prebuilt_artifact"
  exit 0
fi

case "$target_name" in
  macos)
    build_target macos aarch64-apple-darwin
    ;;
  ios-simulator)
    build_target ios-simulator aarch64-apple-ios-sim
    ;;
  ios-device)
    build_target ios-device aarch64-apple-ios
    ;;
  all)
    build_target macos aarch64-apple-darwin
    build_target ios-simulator aarch64-apple-ios-sim
    ;;
esac
