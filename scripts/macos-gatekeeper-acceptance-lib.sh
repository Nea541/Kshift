#!/bin/zsh

# Pure validation helpers for the macOS Gatekeeper acceptance runner.
# This file intentionally uses only tools shipped with macOS.

kga_sha256() {
  /usr/bin/shasum -a 256 "$1" | /usr/bin/awk '{ print tolower($1) }'
}

kga_size_bytes() {
  /usr/bin/stat -f '%z' "$1"
}

kga_checksum_from_sums() {
  local sums_file="$1"
  local name="$2"
  /usr/bin/awk -v target="$name" '
    $2 == target { print tolower($1); count += 1 }
    END { if (count != 1) exit 1 }
  ' "$sums_file"
}

kga_plist_string() {
  local file="$1"
  local key="$2"
  /usr/bin/plutil -extract "$key" raw -o - "$file" 2>/dev/null
}

kga_plist_integer() {
  local file="$1"
  local key="$2"
  /usr/bin/plutil -extract "$key" raw -o - "$file" 2>/dev/null
}

kga_stage_app_with_quarantine() {
  local source_app="$1"
  local destination_root="$2"
  local quarantine_value="$3"
  local destination_app="$destination_root/${source_app:t}"
  /bin/mkdir -p "$destination_root" || return 1
  /usr/bin/ditto "$source_app" "$destination_app" || return 1
  /usr/bin/xattr -w com.apple.quarantine "$quarantine_value" "$destination_app" || return 1
  [[ -n "$(/usr/bin/xattr -p com.apple.quarantine "$destination_app" 2>/dev/null || true)" ]] || return 1
  printf '%s\n' "$destination_app"
}

kga_version_ge() {
  local current="$1"
  local minimum="$2"
  local -a current_parts minimum_parts
  current_parts=("${(@s:.:)current}")
  minimum_parts=("${(@s:.:)minimum}")
  integer i value_current value_minimum
  for (( i = 1; i <= 4; i++ )); do
    value_current="${current_parts[i]:-0}"
    value_minimum="${minimum_parts[i]:-0}"
    [[ "$value_current" == <-> && "$value_minimum" == <-> ]] || return 1
    if (( value_current > value_minimum )); then
      return 0
    fi
    if (( value_current < value_minimum )); then
      return 1
    fi
  done
  return 0
}

kga_find_single_app() {
  local root="$1"
  local -a apps
  apps=("${(@f)$(/usr/bin/find "$root" -maxdepth 2 -type d -name '*.app' -print 2>/dev/null)}")
  apps=(${apps:#})
  if (( ${#apps[@]} != 1 )); then
    return 1
  fi
  printf '%s\n' "${apps[1]}"
}

kga_validate_release() {
  local artifact="$1"
  local manifest="$2"
  local sums_file="$3"
  local policy_file="${4:-}"
  local expected_tag="${5:-}"

  KGA_ERROR=''
  KGA_PRODUCT=''
  KGA_VERSION=''
  KGA_TAG=''
  KGA_CHANNEL=''
  KGA_SOURCE_COMMIT=''
  KGA_SIGNING_STATUS=''
  KGA_ASSET_NAME=''
  KGA_ASSET_SHA256=''
  KGA_ASSET_SIZE_BYTES=''
  KGA_ACTUAL_SHA256=''
  KGA_ACTUAL_SIZE_BYTES=''
  KGA_MANIFEST_SHA256=''
  KGA_MANIFEST_EXPECTED_SHA256=''

  if [[ ! -f "$artifact" ]]; then
    KGA_ERROR="artifact is not a regular readable file: $artifact"
    return 1
  fi
  if [[ ! -f "$manifest" ]]; then
    KGA_ERROR="manifest is not a regular readable file: $manifest"
    return 1
  fi
  if [[ ! -f "$sums_file" ]]; then
    KGA_ERROR="SHA256SUMS is not a regular readable file: $sums_file"
    return 1
  fi
  if ! /usr/bin/plutil -convert json -o /dev/null "$manifest" >/dev/null 2>&1; then
    KGA_ERROR='manifest is not valid JSON/plist'
    return 1
  fi

  KGA_PRODUCT="$(kga_plist_string "$manifest" product || true)"
  KGA_VERSION="$(kga_plist_string "$manifest" version || true)"
  KGA_TAG="$(kga_plist_string "$manifest" tag || true)"
  KGA_CHANNEL="$(kga_plist_string "$manifest" channel || true)"
  KGA_SOURCE_COMMIT="$(kga_plist_string "$manifest" source_commit || true)"
  KGA_SIGNING_STATUS="$(kga_plist_string "$manifest" signing.status || true)"
  local schema_version
  schema_version="$(kga_plist_integer "$manifest" schema_version || true)"
  local release_status
  release_status="$(kga_plist_string "$manifest" release_status || true)"

  [[ "$schema_version" == '1' ]] || { KGA_ERROR="unsupported manifest schema_version: ${schema_version:-<missing>}"; return 1; }
  [[ "$KGA_PRODUCT" == 'Kshift' ]] || { KGA_ERROR="manifest product must be Kshift: ${KGA_PRODUCT:-<missing>}"; return 1; }
  [[ "$KGA_CHANNEL" == 'stable' ]] || { KGA_ERROR="manifest channel must be stable: ${KGA_CHANNEL:-<missing>}"; return 1; }
  [[ "$release_status" == 'promoted' ]] || { KGA_ERROR="manifest release_status must be promoted: ${release_status:-<missing>}"; return 1; }
  [[ "$KGA_TAG" == v* ]] || { KGA_ERROR="manifest tag must start with v: ${KGA_TAG:-<missing>}"; return 1; }
  if [[ -n "$expected_tag" && "$KGA_TAG" != "$expected_tag" ]]; then
    KGA_ERROR="tag mismatch: manifest=$KGA_TAG expected=$expected_tag"
    return 1
  fi
  [[ "$KGA_SOURCE_COMMIT" =~ '^[0-9a-f]{40}$' ]] || { KGA_ERROR='manifest source_commit must be 40 lowercase hex characters'; return 1; }
  [[ "$KGA_SIGNING_STATUS" == (ad-hoc|signed|notarized) ]] || { KGA_ERROR="unsupported manifest signing status: ${KGA_SIGNING_STATUS:-<missing>}"; return 1; }

  if [[ -n "$policy_file" ]]; then
    if [[ ! -f "$policy_file" ]]; then
      KGA_ERROR="policy is not a regular readable file: $policy_file"
      return 1
    fi
    if ! /usr/bin/plutil -convert json -o /dev/null "$policy_file" >/dev/null 2>&1; then
      KGA_ERROR='policy is not valid JSON/plist'
      return 1
    fi
    local policy_signing candidate_policy_status=''
    integer policy_index
    for (( policy_index = 0; policy_index < 16; policy_index++ )); do
      policy_signing="$(kga_plist_string "$policy_file" "stable_signing.macos.$policy_index" || true)"
      [[ -n "$policy_signing" ]] || break
      if [[ "$policy_signing" == "$KGA_SIGNING_STATUS" ]]; then
        candidate_policy_status="$policy_signing"
        break
      fi
    done
    [[ -n "$candidate_policy_status" ]] || { KGA_ERROR="policy does not allow macOS signing status: $KGA_SIGNING_STATUS"; return 1; }
  fi

  KGA_ASSET_NAME="${artifact:t}"
  local index='' candidate=''
  integer i
  for (( i = 0; i < 256; i++ )); do
    candidate="$(kga_plist_string "$manifest" "assets.$i.name" || true)"
    [[ -n "$candidate" ]] || break
    if [[ "$candidate" == "$KGA_ASSET_NAME" ]]; then
      index="$i"
      break
    fi
  done
  [[ -n "$index" ]] || { KGA_ERROR="manifest has no asset named $KGA_ASSET_NAME"; return 1; }

  local platform architecture role signing_status
  platform="$(kga_plist_string "$manifest" "assets.$index.platform" || true)"
  architecture="$(kga_plist_string "$manifest" "assets.$index.architecture" || true)"
  role="$(kga_plist_string "$manifest" "assets.$index.role" || true)"
  signing_status="$(kga_plist_string "$manifest" "assets.$index.signing_status" || true)"
  KGA_ASSET_SHA256="$(kga_plist_string "$manifest" "assets.$index.sha256" || true)"
  KGA_ASSET_SIZE_BYTES="$(kga_plist_integer "$manifest" "assets.$index.size_bytes" || true)"

  [[ "$platform" == 'macos' ]] || { KGA_ERROR="asset platform must be macos: ${platform:-<missing>}"; return 1; }
  [[ "$architecture" == 'arm64' ]] || { KGA_ERROR="asset architecture must be arm64: ${architecture:-<missing>}"; return 1; }
  [[ "$role" == 'application' ]] || { KGA_ERROR="asset role must be application: ${role:-<missing>}"; return 1; }
  [[ "$signing_status" == (ad-hoc|signed|notarized) ]] || { KGA_ERROR="unsupported asset signing status: ${signing_status:-<missing>}"; return 1; }
  [[ "$signing_status" == "$KGA_SIGNING_STATUS" ]] || { KGA_ERROR='manifest and asset signing status differ'; return 1; }
  [[ "$KGA_ASSET_SHA256" =~ '^[0-9a-f]{64}$' ]] || { KGA_ERROR='asset sha256 in manifest is malformed'; return 1; }
  [[ "$KGA_ASSET_SIZE_BYTES" =~ '^[0-9]+$' ]] || { KGA_ERROR='asset size_bytes in manifest is malformed'; return 1; }

  local listed_asset_sha listed_manifest_sha manifest_name
  listed_asset_sha="$(kga_checksum_from_sums "$sums_file" "$KGA_ASSET_NAME" || true)"
  [[ -n "$listed_asset_sha" ]] || { KGA_ERROR="SHA256SUMS has no unique entry for $KGA_ASSET_NAME"; return 1; }
  [[ "$listed_asset_sha" == "$KGA_ASSET_SHA256" ]] || { KGA_ERROR='artifact hash differs between manifest and SHA256SUMS'; return 1; }

  manifest_name="${manifest:t}"
  KGA_MANIFEST_EXPECTED_SHA256="$(kga_checksum_from_sums "$sums_file" "$manifest_name" || true)"
  [[ -n "$KGA_MANIFEST_EXPECTED_SHA256" ]] || { KGA_ERROR="SHA256SUMS has no unique entry for manifest $manifest_name"; return 1; }
  KGA_MANIFEST_SHA256="$(kga_sha256 "$manifest")"
  [[ "$KGA_MANIFEST_SHA256" == "$KGA_MANIFEST_EXPECTED_SHA256" ]] || { KGA_ERROR='manifest SHA-256 does not match SHA256SUMS'; return 1; }

  KGA_ACTUAL_SHA256="$(kga_sha256 "$artifact")"
  KGA_ACTUAL_SIZE_BYTES="$(kga_size_bytes "$artifact")"
  [[ "$KGA_ACTUAL_SHA256" == "$KGA_ASSET_SHA256" ]] || { KGA_ERROR="artifact SHA-256 mismatch: actual=$KGA_ACTUAL_SHA256 expected=$KGA_ASSET_SHA256"; return 1; }
  [[ "$KGA_ACTUAL_SIZE_BYTES" == "$KGA_ASSET_SIZE_BYTES" ]] || { KGA_ERROR="artifact size mismatch: actual=$KGA_ACTUAL_SIZE_BYTES expected=$KGA_ASSET_SIZE_BYTES"; return 1; }

  return 0
}
