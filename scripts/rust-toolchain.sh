#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
file="$root/rust-toolchain.toml"

# QA-RUST-001 requires one exact release version, not a moving channel.
channel="$(sed -nE 's/^[[:space:]]*channel[[:space:]]*=[[:space:]]*"([^"]*)"[[:space:]]*(#.*)?$/\1/p' "$file")"
if [[ ! "$channel" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Expected one exact Rust version (MAJOR.MINOR.PATCH) in $file" >&2
  exit 2
fi

case "${1:-}" in
  channel)
    printf '%s\n' "$channel"
    ;;
  run)
    shift
    if [[ $# == 0 ]]; then
      echo 'rust-toolchain.sh run requires a command' >&2
      exit 2
    fi

    if ! rustup_bin="$(command -v rustup)"; then
      # Xcode build phases may have a restricted PATH.
      for candidate in "$HOME/.cargo/bin/rustup" /opt/homebrew/bin/rustup /usr/local/bin/rustup; do
        if [[ -x "$candidate" ]]; then
          rustup_bin="$candidate"
          break
        fi
      done
    fi
    if [[ -z "$rustup_bin" ]]; then
      echo "rustup is required to resolve Rust $channel from $file" >&2
      exit 1
    fi

    if ! rustc_bin="$("$rustup_bin" which --toolchain "$channel" rustc)"; then
      echo "Cannot resolve pinned Rust $channel from $file; run: rustup toolchain install $channel" >&2
      exit 1
    fi
    toolchain_bin="$(dirname "$rustc_bin")"
    if [[ ! -x "$rustc_bin" || ! -x "$toolchain_bin/cargo" ]]; then
      echo "Pinned Rust $channel is missing rustc or cargo in $toolchain_bin" >&2
      exit 1
    fi

    export PATH="$toolchain_bin:$(dirname "$rustup_bin"):$PATH"
    export RUSTUP_TOOLCHAIN="$channel"
    exec "$@"
    ;;
  *)
    echo 'Usage: rust-toolchain.sh channel | run COMMAND [ARGS...]' >&2
    exit 2
    ;;
esac
