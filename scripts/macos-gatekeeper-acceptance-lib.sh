#!/bin/zsh

# Pure validation helpers for the macOS Gatekeeper acceptance runner.
# This file intentionally uses only tools shipped with macOS.

kga_canonical_path() {
  local path="$1"
  [[ -e "$path" ]] || return 1
  local directory base
  directory="$(cd "$(/usr/bin/dirname "$path")" && pwd -P)" || return 1
  base="$(/usr/bin/basename "$path")"
  printf '%s/%s\n' "$directory" "$base"
}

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

kga_version_ge() {
  local current="$1"
  local minimum="$2"
  [[ "$current" =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || return 1
  [[ "$minimum" =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]] || return 1
  local -a current_parts minimum_parts
  current_parts=("${(@s:.:)current}")
  minimum_parts=("${(@s:.:)minimum}")
  (( ${#current_parts[@]} >= 2 && ${#current_parts[@]} <= 3 )) || return 1
  (( ${#minimum_parts[@]} >= 2 && ${#minimum_parts[@]} <= 3 )) || return 1
  integer i value_current value_minimum
  for (( i = 1; i <= 3; i++ )); do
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

kga_is_thin_arm64_macho() {
  local executable="$1"
  [[ -f "$executable" ]] || return 1
  local size hex
  size="$(/usr/bin/stat -f '%z' "$executable" 2>/dev/null || true)"
  [[ "$size" == <-> ]] && (( size >= 32 )) || return 1
  hex="$(/usr/bin/od -An -v -tx1 -N 32 "$executable" 2>/dev/null | /usr/bin/tr -d '[:space:]')"
  [[ "${hex[1,8]}" == 'cffaedfe' ]] || return 1
  [[ "${hex[9,16]}" == '0c000001' ]] || return 1
  [[ "${hex[25,32]}" == '02000000' ]] || return 1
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


kga_quarantine_timestamp() {
  local marker="$1"
  local flags timestamp agent event_id extra
  IFS=';' read -r flags timestamp agent event_id extra <<< "$marker"
  [[ -z "$extra" ]] || return 1
  [[ "$flags" =~ '^[0-9A-Fa-f]{4}$' ]] || return 1
  [[ "$timestamp" =~ '^[0-9A-Fa-f]{8,9}$' ]] || return 1
  [[ "$event_id" =~ '^[0-9A-Fa-f-]{8,64}$' ]] || return 1
  [[ "$event_id" != '00000000-0000-0000-0000-000000000000' ]] || return 1
  local seconds now limit
  seconds=$((16#$timestamp))
  now="$(/bin/date +%s)"
  limit=$((now + 86400))
  (( seconds >= 1577836800 && seconds <= limit )) || return 1
  printf '%s\n' "$seconds"
}

kga_natural_quarantine_ok() {
  local marker="$1"
  local mode="${2:-browser}"
  [[ "$marker" != *KshiftGatekeeperAcceptance* ]] || return 1
  kga_quarantine_timestamp "$marker" >/dev/null || return 1
  local flags timestamp agent event_id extra
  IFS=';' read -r flags timestamp agent event_id extra <<< "$marker"
  local browser_agents='Safari|Google Chrome|Firefox|Microsoft Edge|Brave Browser|Arc|com.apple.Safari'
  if [[ "$agent" =~ "^($browser_agents)$" ]]; then
    return 0
  fi
  if [[ "$mode" == 'zip_app' && "$agent" == 'com.apple.archiveutility' ]]; then
    return 0
  fi
  return 1
}

kga_identity_inventory_ok() {
  local inventory_rc="$1"
  local inventory_file="$2"
  KGA_INVENTORY_ERROR=''
  if (( inventory_rc != 0 )); then
    KGA_INVENTORY_ERROR="security inventory command failed with exit $inventory_rc"
    return 1
  fi
  local count
  count="$(/usr/bin/grep -Ec '[0-9A-Fa-f]{40}' "$inventory_file" 2>/dev/null || true)"
  if [[ "$count" != '0' ]]; then
    KGA_INVENTORY_ERROR="$count valid code-signing identities detected"
    return 1
  fi
  return 0
}

kga_empty_inventory_ok() {
  local inventory_rc="$1"
  local inventory_file="$2"
  KGA_INVENTORY_ERROR=''
  if (( inventory_rc != 0 )); then
    KGA_INVENTORY_ERROR="inventory command failed with exit $inventory_rc"
    return 1
  fi
  if [[ -s "$inventory_file" ]]; then
    KGA_INVENTORY_ERROR='inventory is not empty'
    return 1
  fi
  return 0
}

kga_validate_host_attestation() {
  local attestation="$1"
  local expected_uuid="$2"
  local expected_serial="$3"
  local expected_model="$4"
  local ci_present="$5"
  local vmm_present="$6"

  KGA_ATTESTATION_ERROR=''
  KGA_ATTESTATION_FINGERPRINT=''
  KGA_ATTESTATION_SHA256=''
  if [[ ! -f "$attestation" ]]; then
    KGA_ATTESTATION_ERROR="host attestation is not a regular readable file: $attestation"
    return 1
  fi
  if ! /usr/bin/plutil -convert json -o /dev/null "$attestation" >/dev/null 2>&1; then
    KGA_ATTESTATION_ERROR='host attestation is not valid JSON/plist'
    return 1
  fi

  local schema issue kind development ci vm screen_clean sensitive download_method open_method quarantine_modified
  local uuid serial model attested_by approved_by attested_at
  schema="$(kga_plist_integer "$attestation" schema_version || true)"
  issue="$(kga_plist_integer "$attestation" issue || true)"
  kind="$(kga_plist_string "$attestation" environment_kind || true)"
  development="$(kga_plist_string "$attestation" development_host || true)"
  ci="$(kga_plist_string "$attestation" ci || true)"
  vm="$(kga_plist_string "$attestation" virtual_machine || true)"
  screen_clean="$(kga_plist_string "$attestation" screen_clean || true)"
  sensitive="$(kga_plist_string "$attestation" no_sensitive_content || true)"
  download_method="$(kga_plist_string "$attestation" artifact_download_method || true)"
  open_method="$(kga_plist_string "$attestation" artifact_open_method || true)"
  quarantine_modified="$(kga_plist_string "$attestation" manual_quarantine_modification || true)"
  uuid="$(kga_plist_string "$attestation" host_uuid || true)"
  serial="$(kga_plist_string "$attestation" hardware_serial || true)"
  model="$(kga_plist_string "$attestation" machine_model || true)"
  attested_by="$(kga_plist_string "$attestation" attested_by || true)"
  approved_by="$(kga_plist_string "$attestation" approved_by || true)"
  attested_at="$(kga_plist_string "$attestation" attested_at || true)"

  [[ "$schema" == '1' ]] || { KGA_ATTESTATION_ERROR='attestation schema_version must be 1'; return 1; }
  [[ "$issue" == '184' ]] || { KGA_ATTESTATION_ERROR='attestation issue must be 184'; return 1; }
  [[ "$kind" == 'physical_external' ]] || { KGA_ATTESTATION_ERROR='environment_kind must be physical_external'; return 1; }
  [[ "$development" == 'false' ]] || { KGA_ATTESTATION_ERROR='development_host must be false'; return 1; }
  [[ "$ci" == 'false' ]] || { KGA_ATTESTATION_ERROR='ci must be false'; return 1; }
  [[ "$vm" == 'false' ]] || { KGA_ATTESTATION_ERROR='virtual_machine must be false'; return 1; }
  [[ "$screen_clean" == 'true' ]] || { KGA_ATTESTATION_ERROR='screen_clean must be true before screenshots are captured'; return 1; }
  [[ "$sensitive" == 'true' ]] || { KGA_ATTESTATION_ERROR='no_sensitive_content must be true before screenshots are captured'; return 1; }
  [[ "$download_method" == 'browser' ]] || { KGA_ATTESTATION_ERROR='artifact_download_method must be browser'; return 1; }
  [[ "$open_method" == 'finder' ]] || { KGA_ATTESTATION_ERROR='artifact_open_method must be finder'; return 1; }
  [[ "$quarantine_modified" == 'false' ]] || { KGA_ATTESTATION_ERROR='manual_quarantine_modification must be false'; return 1; }
  [[ "$ci_present" == '0' ]] || { KGA_ATTESTATION_ERROR='CI environment variables are present'; return 1; }
  [[ "$vmm_present" == '0' ]] || { KGA_ATTESTATION_ERROR="kern.hv_vmm_present must be 0: ${vmm_present:-unknown}"; return 1; }
  [[ -n "$uuid" && "$uuid" == "$expected_uuid" ]] || { KGA_ATTESTATION_ERROR='attestation host_uuid does not match this Mac'; return 1; }
  [[ -n "$serial" && "$serial" == "$expected_serial" ]] || { KGA_ATTESTATION_ERROR='attestation hardware_serial does not match this Mac'; return 1; }
  [[ -n "$model" && "$model" == "$expected_model" ]] || { KGA_ATTESTATION_ERROR='attestation machine_model does not match this Mac'; return 1; }
  [[ -n "$attested_by" ]] || { KGA_ATTESTATION_ERROR='attested_by is required'; return 1; }
  [[ "$approved_by" == '@wyz541' ]] || { KGA_ATTESTATION_ERROR='approved_by must be @wyz541'; return 1; }
  [[ "$attested_at" =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' ]] || { KGA_ATTESTATION_ERROR='attested_at must be UTC ISO-8601'; return 1; }

  KGA_ATTESTATION_FINGERPRINT="$(printf '%s\n%s\n%s\n' "$uuid" "$serial" "$model" | /usr/bin/shasum -a 256 | /usr/bin/awk '{ print $1 }')"
  KGA_ATTESTATION_SHA256="$(kga_sha256 "$attestation")"
  return 0
}

kga_process_command_matches_exact() {
  local expected_path="$1"
  local process_output="$2"
  [[ "$process_output" == "$expected_path" || "$process_output" == "$expected_path "* ]]
}

kga_process_command_matches_translocated() {
  local expected_app_name="$1"
  local expected_executable="$2"
  local process_output="$3"
  local escaped_app="${expected_app_name//./\\.}"
  local escaped_exec="${expected_executable//./\\.}"
  [[ "$process_output" =~ "^/private/var/folders/[^ ]+/AppTranslocation/[^/]+/${escaped_app}/Contents/MacOS/${escaped_exec}( |$)" ]]
}

kga_window_info_matches() {
  local info_file="$1"
  local expected_pid="$2"
  local expected_bundle="$3"
  [[ -s "$info_file" ]] || return 1
  /usr/bin/grep -Eq "\"pid\"[[:space:]]*:[[:space:]]*${expected_pid}([^0-9]|$)" "$info_file" || return 1
  /usr/bin/grep -Fq -- "$expected_bundle" "$info_file" || return 1
  /usr/bin/grep -Eq '"windowCount"[[:space:]]*:[[:space:]]*[1-9][0-9]*' "$info_file"
}

kga_expected_spctl_result() {
  case "$1" in
    ad-hoc) printf 'reject\n' ;;
    signed|notarized) printf 'allow\n' ;;
    *) return 1 ;;
  esac
}

kga_spctl_actual_result() {
  local actual_rc="$1"
  if (( actual_rc == 0 )); then
    printf 'allow\n'
  elif (( actual_rc == 3 )); then
    printf 'reject\n'
  else
    printf 'tool-failure\n'
  fi
}

kga_spctl_result_matches() {
  local signing_status="$1"
  local actual_rc="$2"
  local expected actual
  expected="$(kga_expected_spctl_result "$signing_status" || true)"
  actual="$(kga_spctl_actual_result "$actual_rc")"
  [[ -n "$expected" && "$actual" != 'tool-failure' && "$actual" == "$expected" ]]
}

kga_syspolicy_event_count() {
  local log_file="$1"
  /usr/bin/grep -Ec '^[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}:[0-9]{2}' "$log_file" 2>/dev/null || true
}

kga_syspolicy_is_correlated() {
  local log_file="$1"
  local bundle_id="$2"
  local artifact_name="$3"
  local executable_name="$4"
  /usr/bin/grep -Eq -- "$bundle_id|$artifact_name|$executable_name" "$log_file" 2>/dev/null
}

kga_sanitize_text_file() {
  local file="$1"
  local runner_user="$2"
  local host_name="$3"
  local home_dir="$4"
  local output="${5:-$file}"
  /usr/bin/awk -v user="$runner_user" -v host="$host_name" -v home="$home_dir" '
    {
      # Avoid bare username substitution because it can corrupt public identifiers.
      if (host != "") gsub(host, "<host>")
      if (home != "") gsub(home, "<home>")
      print
    }
  ' "$file" > "$output"
}

kga_tree_digest() {
  local root="$1"
  [[ -d "$root" ]] || return 1
  (
    cd "$root" || exit 1
    /usr/bin/find . -type f -print | LC_ALL=C /usr/bin/sort | while IFS= read -r file; do
      /usr/bin/shasum -a 256 "$file"
    done
  ) | /usr/bin/shasum -a 256 | /usr/bin/awk '{ print $1 }'
}

kga_clean_exit_ok() {
  local exited="$1"
  local exit_method="$2"
  [[ "$exited" == '1' && "$exit_method" == 'apple-event' ]]
}

kga_screenshot_confirmation_ok() {
  local confirmed="$1"
  local image="$2"
  [[ "$confirmed" == '1' && -s "$image" ]]
}


kga_syspolicy_evidence_ok() {
  local log_rc="$1"
  local event_count="$2"
  [[ "$log_rc" == '0' ]] && [[ "$event_count" == <-> ]] && (( event_count > 0 ))
}

kga_mount_point_for_image() {
  local info_file="$1"
  local artifact_path="$2"
  local app_path="$3"
  integer image_index entity_index
  local image_path canonical_image mount_point
  for (( image_index = 0; image_index < 64; image_index++ )); do
    image_path="$(kga_plist_string "$info_file" "images.$image_index.image-path" || true)"
    [[ -n "$image_path" ]] || continue
    canonical_image="$(kga_canonical_path "$image_path" 2>/dev/null || true)"
    [[ "$canonical_image" == "$artifact_path" ]] || continue
    for (( entity_index = 0; entity_index < 32; entity_index++ )); do
      mount_point="$(kga_plist_string "$info_file" "images.$image_index.system-entities.$entity_index.mount-point" || true)"
      if [[ -n "$mount_point" ]]; then
        canonical_mount="$(kga_canonical_path "$mount_point" 2>/dev/null || true)"
        if [[ -n "$canonical_mount" && "$app_path" == "$canonical_mount"/* ]]; then
          printf '%s\n' "$canonical_mount"
          return 0
        fi
      fi
    done
  done
  return 1
}

kga_first_open_classification_matches() {
  local signing_status="$1"
  local prompt_observed="$2"
  local classification="$3"
  if [[ "$signing_status" == 'ad-hoc' ]]; then
    [[ "$prompt_observed" == '1' && "$classification" == 'blocked' ]]
  elif [[ "$signing_status" == (signed|notarized) ]]; then
    [[ "$prompt_observed" == '0' || "$classification" == 'allowed' ]]
  else
    return 1
  fi
}

kga_validate_external_receipt() {
  local api_json="$1"
  local expected_comment_id="$2"
  local attestation_sha256="$3"
  local host_fingerprint_sha256="$4"
  local attested_at="$5"
  local expected_issue="${6:-184}"
  local max_age_seconds="${7:-86400}"

  KGA_RECEIPT_ERROR=''
  KGA_RECEIPT_CREATED_AT=''
  KGA_RECEIPT_BODY_SHA256=''
  if [[ ! -f "$api_json" ]]; then
    KGA_RECEIPT_ERROR='receipt API response is missing'
    return 1
  fi
  if ! /usr/bin/plutil -convert json -o /dev/null "$api_json" >/dev/null 2>&1; then
    KGA_RECEIPT_ERROR='receipt API response is not valid JSON'
    return 1
  fi
  local id login body created updated issue_url
  id="$(kga_plist_integer "$api_json" id || true)"
  login="$(kga_plist_string "$api_json" user.login || true)"
  body="$(kga_plist_string "$api_json" body || true)"
  created="$(kga_plist_string "$api_json" created_at || true)"
  updated="$(kga_plist_string "$api_json" updated_at || true)"
  issue_url="$(kga_plist_string "$api_json" issue_url || true)"

  [[ "$id" == "$expected_comment_id" ]] || { KGA_RECEIPT_ERROR='receipt comment id mismatch'; return 1; }
  [[ "$login" == 'wyz541' ]] || { KGA_RECEIPT_ERROR='receipt author is not @wyz541'; return 1; }
  [[ "$issue_url" == "https://api.github.com/repos/wyz541/Kshift/issues/$expected_issue" ]] || { KGA_RECEIPT_ERROR='receipt issue_url mismatch'; return 1; }
  [[ "$created" == "$updated" ]] || { KGA_RECEIPT_ERROR='receipt comment was edited; immutable receipt required'; return 1; }
  /usr/bin/grep -Fq -- "issue=$expected_issue" <<< "$body" || { KGA_RECEIPT_ERROR='receipt issue token missing'; return 1; }
  /usr/bin/grep -Fq -- "attestation_sha256=$attestation_sha256" <<< "$body" || { KGA_RECEIPT_ERROR='receipt attestation hash missing'; return 1; }
  /usr/bin/grep -Fq -- "host_fingerprint_sha256=$host_fingerprint_sha256" <<< "$body" || { KGA_RECEIPT_ERROR='receipt host fingerprint missing'; return 1; }
  /usr/bin/grep -Fq -- 'approved_by=@wyz541' <<< "$body" || { KGA_RECEIPT_ERROR='receipt approval token missing'; return 1; }
  /usr/bin/grep -Fq -- 'external_host=physical_external' <<< "$body" || { KGA_RECEIPT_ERROR='receipt physical-host token missing'; return 1; }

  local receipt_epoch attested_epoch now age attestation_age
  receipt_epoch="$(/bin/date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$created" '+%s' 2>/dev/null || true)"
  attested_epoch="$(/bin/date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$attested_at" '+%s' 2>/dev/null || true)"
  [[ "$receipt_epoch" == <-> && "$attested_epoch" == <-> ]] || { KGA_RECEIPT_ERROR='receipt or attestation timestamp is invalid'; return 1; }
  now="$(/bin/date +%s)"
  age=$((now - receipt_epoch))
  attestation_age=$((now - attested_epoch))
  (( age >= -300 && age <= max_age_seconds )) || { KGA_RECEIPT_ERROR='receipt is stale or from the future'; return 1; }
  (( attestation_age >= -300 && attestation_age <= max_age_seconds )) || { KGA_RECEIPT_ERROR='attestation is stale or from the future'; return 1; }
  (( receipt_epoch >= attested_epoch - 300 )) || { KGA_RECEIPT_ERROR='receipt predates attestation'; return 1; }
  (( receipt_epoch <= attested_epoch + max_age_seconds )) || { KGA_RECEIPT_ERROR='receipt is separated from attestation by too long'; return 1; }

  KGA_RECEIPT_CREATED_AT="$created"
  KGA_RECEIPT_BODY_SHA256="$(printf '%s' "$body" | /usr/bin/shasum -a 256 | /usr/bin/awk '{ print $1 }')"
  return 0
}

kga_quarantine_fresh() {
  local marker="$1"
  local max_age_seconds="${2:-86400}"
  local timestamp now age
  timestamp="$(kga_quarantine_timestamp "$marker" || true)"
  [[ "$timestamp" == <-> ]] || return 1
  now="$(/bin/date +%s)"
  age=$((now - timestamp))
  (( age >= -300 && age <= max_age_seconds ))
}
