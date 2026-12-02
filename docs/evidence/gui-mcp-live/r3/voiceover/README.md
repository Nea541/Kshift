---
slug: /evidence/gui-mcp-live/r3/voiceover
title: VoiceOver caption probe summary
type: report
status: review
updated: "2026-12-02"
keywords:
  - VoiceOver
  - caption panel
  - accessibility evidence
description: Native VoiceOver Caption Panel evidence for live R3 predicted and factual delays on macOS and iOS.
---

# VoiceOver caption probe summary

Real VoiceOver Caption Panel output distinguishes predicted delay from factual delay on both macOS and iOS. The macOS follow-up closes the evidence gap, not issue #192 or the separate release acceptance.

## iOS summary

| Run | Time (+08:00) | Result |
| --- | --- | --- |
| iOS demo fixture | 2026-12-02 13:46:50–13:47:37 | 1 passed / 0 failed / 0 skipped |
| iOS R3 live fixture | 2026-12-02 13:47:40–13:48:31 | 1 passed / 0 failed / 0 skipped |

`KshiftVoiceOverProbeUITests/testVoiceOverCaptions` and `testVoiceOverPredictionAndFactCaptions` passed against the dedicated iPhone 18 Pro Simulator, iOS 27.0 (24A434), Xcode 27.2. VoiceOver was running (`VOTIsRunningKey = 1`, `VoiceOverTouchEnabled = 1`) and `VoiceOverCaptionPanelEnabled = true`.

- [Board loaded caption](ios/board-loaded-voiceover-caption.png): `Kshift Dev, Launch Room, 已加载`
- [Factual delay caption](ios/factual-delay-voiceover-caption.png): `实现跨日甘特行, 11-30 至 12-03, 原计划 11-30 至 12-01, 延期 2 天, 1…`
- [R3 live predicted caption](ios/predicted-delay-voiceover-caption.png): `预计延期 3 天`
- [R3 live factual caption](ios/factual-delay-live-voiceover-caption.png): `Linkage root, 11-29 至 12-01, 原计划 11-27 至 11-29, 延期 2 天, 负责…`
- [Runtime and caption settings](ios/probe.txt)
- [Demo xcresult summary](ios/demo-summary.json)
- [Live xcresult summary](ios/live-summary.json)
- [Script result](ios/script-result.txt)
- [Screenshot hashes](ios/screenshots.sha256)

These are caption-panel screenshots, not AX-tree dumps. The focused Gantt row is outlined by VoiceOver and the bottom caption contains the spoken task text.

## Live R3 run

The live TLS fixture was reached after passing the CA PEM in both test-runner and app launch environments. The VoiceOver caption panel independently displayed `预计延期 3 天` for the prediction node and `延期 2 天` for the factual Gantt row.

## macOS live R3 run

On 2026-12-02 (UTC+08:00), `Kshift Dev` built from `07be88baabf5d65fd3434afee8d5f9eda84c6532` ran on a MacBook Pro (MacBookPro18,2), macOS 27.0.1 (26A434), Xcode 27.2 (27B52). The app used a separate local TLS server and a disposable PostgreSQL 18 database. The R3 fixture's linked GUI edit committed revision 6; the typed client confirmed that the forecast also came from revision 6. The two platforms used different fixture runs, so their delay counts differ.

| Live target | What the native panel displayed |
| --- | --- |
| `A Root` Gantt row | [`延期 1 天`](macos/factual-delay-caption.png) with the task name and original and current dates |
| `A Root` separate prediction label | [`预计延期 4 天`](macos/predicted-delay-caption.png) |
| `C Missing dates` separate prediction label | [`预计延期未知：缺少可信的计划起止日期`](macos/unknown-prediction-caption.png) |

The three PNGs were taken directly from the on-screen window owned by the macOS `VoiceOver` process, not from the Kshift window or its AX tree. Both `A Root` and `B Child` visually show a four-day forecast. The [redacted same-screen frame](macos/predicted-delay-in-context-redacted.png) corroborates the target: the narrow VoiceOver outline is on the forecast immediately below `A Root`, and the native panel shows `预计延期 4 天` in the same frame. It is one original desktop capture with unrelated pixels and metadata removed, not a composite or a replacement for the original Caption Panel PNG. The [separate Gantt context](macos/live-gantt-context.png) has no caption and is not speech evidence.

See the [runtime and navigation record](macos/runtime.txt), [server TLS and capture provenance](macos/provenance.json), [linked GUI receipt](macos/gui-receipt.json), [typed-client checkpoint extract](macos/r3-checkpoint-extract.json), and [SHA-256 manifest](macos/SHA256SUMS).

### Reproduce macOS capture

Use a dedicated GUI session, the existing Xcode and Rust toolchains, `jq`, and PostgreSQL 18. The fixture uses an **isolated, disposable database** on the local PostgreSQL 18 instance and the repository's localhost TLS fixtures. Export `KSHIFT_LIVE_UI_ADMIN_URL` pointing to that instance's admin database without writing credentials into the repo. Use the block below as a Bash script invoked from the repository root in an interactive terminal. This probe seeds r5 and does the **linked edit first** to reach r6. Do not use the full `mcp-r3` run to reproduce these revision numbers: that scenario performs a single-task change at r6 and the linked change at r8, then exits and cleans up.

```bash
set -euo pipefail
umask 077
: "${KSHIFT_LIVE_UI_ADMIN_URL:?Set the admin URL for dedicated local PostgreSQL 18}"
root="$PWD"
mkdir -p "$HOME/workspace/scratch"
scratch="$(mktemp -d "$HOME/workspace/scratch/kshift-macos-vo.XXXXXX")"
printf 'Private run files: %s\n' "$scratch"
admin="$KSHIFT_LIVE_UI_ADMIN_URL"
db="kshift_voiceover_$(date +%s)_$$"
db_created=0
server_pid=""
gui_pid=""
cleanup() {
  for pid in "$gui_pid" "$server_pid"; do
    if [ -n "$pid" ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  if [ "$db_created" = 1 ]; then
    psql "$admin" -v ON_ERROR_STOP=1 -q -c "DROP DATABASE \"$db\" WITH (FORCE)" ||
      printf 'Could not drop disposable fixture database %s\n' "$db" >&2
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

./scripts/rust-toolchain.sh run cargo build --locked --offline -p kshift-server
./scripts/rust-toolchain.sh run cargo build --locked --offline -p kshift-client --example live_ui_fixture
KSHIFT_CARGO_OFFLINE=1 ./scripts/build-ffi.sh macos
xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData build
swiftc scripts/drive-macos-live-r3.swift -o "$scratch/drive-macos-r3"

export KSHIFT_ACTOR_ID=11111111-1111-4111-8111-111111111111
export KSHIFT_TOKEN="$(openssl rand -hex 24)"
database_url="${admin%/*}/$db"
export KSHIFT_CA_PATH="$root/fixtures/tls/ca.pem" KSHIFT_TLS_DOMAIN=localhost
port="$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')"
export KSHIFT_ENDPOINT="https://localhost:$port"
server="$root/target/debug/kshift-server"
fixture="$root/target/debug/examples/live_ui_fixture"
psql "$admin" -v ON_ERROR_STOP=1 -q -c "CREATE DATABASE \"$db\""
db_created=1
KSHIFT_DATABASE_URL="$database_url" "$server" migrate > "$scratch/migrate.json"
printf '{"id":"%s","display_name":"Fixture Owner","is_admin":true}\n' "$KSHIFT_ACTOR_ID" |
  KSHIFT_DATABASE_URL="$database_url" "$server" bootstrap-user
hash="$(printf '%s' "$KSHIFT_TOKEN" | shasum -a 256 | cut -d' ' -f1)"
printf '{"tokens":[{"sha256":"%s","user_id":"%s"}]}\n' "$hash" "$KSHIFT_ACTOR_ID" > "$scratch/auth.json"
KSHIFT_DATABASE_URL="$database_url" KSHIFT_AUTH_FILE="$scratch/auth.json" \
  KSHIFT_BIND_ADDR="127.0.0.1:$port" \
  KSHIFT_TLS_CERT_PATH="$root/fixtures/tls/server.pem" \
  KSHIFT_TLS_KEY_PATH="$root/fixtures/tls/server-key.pem" RUST_LOG=kshift_server=info \
  "$server" serve > "$scratch/server.log" 2>&1 &
server_pid=$!
for attempt in {1..40}; do
  kill -0 "$server_pid"
  if nc -z 127.0.0.1 "$port"; then break; fi
  sleep 0.25
done
nc -z 127.0.0.1 "$port"
"$fixture" --r3-seed "$scratch/fixture.json"
root_task="$(jq -er .root "$scratch/fixture.json")"
reason='macOS VoiceOver evidence fixture'
app="$root/build/DerivedData/Build/Products/Debug/Kshift-macOS.app"
KSHIFT_DEMO_MODE=0 KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_INITIAL_VIEW_MODE=board \
  KSHIFT_R3_LIVE_RECEIPT="$scratch/gui-receipt.json" KSHIFT_R3_LIVE_REASON="$reason" \
  "$app/Contents/MacOS/Kshift-macOS" > "$scratch/gui.log" 2>&1 &
gui_pid=$!
"$scratch/drive-macos-r3" "$gui_pid" "$root_task" "$scratch/gui-receipt.json" linked "$reason"
KSHIFT_R3_STAGE=voiceover "$fixture" --r3-probe "$scratch/fixture.json" > "$scratch/checkpoint.json"
jq -e '.operation == "linked" and .revision == 6' "$scratch/gui-receipt.json"
jq -e '.revision == 6 and .prediction.source_revision == 6' "$scratch/checkpoint.json"
printf 'Keep this process up; capture VoiceOver from another terminal or the keyboard first.\n'
read -r -p 'Press Return after capture to stop the fixture and drop its database: ' _
```

The driver needs macOS Accessibility permission. Once it returns, keep the script waiting and the app open on **Plan Depth → Gantt**. In VoiceOver Utility → Visuals → Panels and Menus, enable **Show caption panel**. In Navigation, enable **Synchronize keyboard focus and VoiceOver cursor**. If the panel is enabled but is not displayed during focus changes, turn VoiceOver off and back on in System Settings → Accessibility → VoiceOver as in the recorded run.

1. Tab to focus, not activate, the `A Root` Gantt row. Capture the factual caption. Press **Control–Option–Right Arrow** once to read the separate forecast. With approved system-wide input, the equivalent command is `osascript -e 'tell application "System Events" to key code 124 using {control down, option down}'`. No VoiceOver scripting-control permission is needed. App-targeted input did not reach the global handler in this session.
2. Use `CGWindowListCopyWindowInfo` to identify the on-screen caption window owned by `VoiceOver` (not the Kshift sheet or full-screen VoiceOver overlay). Capture each caption directly with `/usr/sbin/screencapture -x -o -l <caption-window-id> <output.png>`; window IDs are per session. Before leaving the forecast, also capture one full desktop frame with `/usr/sbin/screencapture -x <private-context.png>` so the native focus outline and caption can be independently matched in the same frame. Review and redact unrelated desktop content before publishing it.
3. **Control–Option–Left Arrow** (`key code 123`) once returns to the factual row, and a second time reads the preceding unknown prediction. Compare the native output with the linked GUI receipt and the r6 typed snapshot; exact forecast days may vary with the date or fixture.
4. Save only non-sensitive evidence, restore any temporary accessibility settings, and press Return in the fixture console to stop the exact app/server PIDs and drop the disposable database. The private scratch directory is retained for review; do not commit its token/hash file, raw desktop or full service log. Verify the checked-in files with `(cd docs/evidence/gui-mcp-live/r3/voiceover/macos && shasum -a 256 -c SHA256SUMS)`.

This was a local GUI probe, not a CI test or an audio recording. The earlier [blocked probes](../voiceover-probe.txt) remain historical; the subsequent macOS run did not rely on the VoiceOver scripting API or substitute AX for speech.

## Rerun iOS

```bash
KSHIFT_VOICEOVER_IOS_DEVICE=<dedicated-udid> ./scripts/probe-voiceover-caption-ios.sh
```

Before running the script, enable VoiceOver and Show Caption Panel in the simulator Settings. The script verifies those runtime preferences, captures the Kshift demo captions, and optionally runs the R3 live prediction/fact pair when endpoint, token, actor, and CA PEM variables are configured. It is local-only because it requires a GUI-capable macOS host, a dedicated Simulator, and system accessibility services.
