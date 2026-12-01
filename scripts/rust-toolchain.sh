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
      if [[ -n "${HOME:-}" && -x "$HOME/.cargo/bin/rustup" ]]; then
        rustup_bin="$HOME/.cargo/bin/rustup"
      else
        for candidate in /opt/homebrew/bin/rustup /usr/local/bin/rustup; do
          if [[ -x "$candidate" ]]; then
            rustup_bin="$candidate"
            break
          fi
        done
      fi
    fi
    if [[ -z "$rustup_bin" ]]; then
      echo "rustup is required to resolve Rust $channel from $file" >&2
      exit 1
    fi

    # Toolchain installation is an explicit setup step, never a side effect of a build.
    export RUSTUP_AUTO_INSTALL=0
    if ! rustc_bin="$("$rustup_bin" which --toolchain "$channel" rustc)"; then
      echo "Cannot resolve pinned Rust $channel from $file; run: rustup toolchain install $channel" >&2
      exit 1
    fi
    toolchain_bin="$(dirname "$rustc_bin")"
    if [[ ! -x "$rustc_bin" || ! -x "$toolchain_bin/cargo" ]]; then
      echo "Pinned Rust $channel is missing rustc or cargo in $toolchain_bin" >&2
      exit 1
    fi

    # Cargo subcommands need the toolchain bin on hosts without rustup proxies.
    export PATH="$toolchain_bin:$(dirname "$rustup_bin"):$PATH"
    export RUSTC="$rustc_bin"
    # Let rustup set up the runtime library paths, including LLVM for rust-objcopy.
    exec "$rustup_bin" run "$channel" "$@"
    ;;
  *)
    echo 'Usage: rust-toolchain.sh channel | run COMMAND [ARGS...]' >&2
    exit 2
    ;;
esac
