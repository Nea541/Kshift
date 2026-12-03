#!/usr/bin/env python3
"""Validate the #197 UX sign-off decision pack and its frozen evidence."""

from __future__ import annotations

import csv
import hashlib
import json
import struct
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
PACK = ROOT / "docs/evidence/acceptance-197/ux-signoff"
MANIFEST_PATH = PACK / "manifest.json"
README_PATH = PACK / "README.md"
EXPECTED_DECISIONS = [f"D{i:02d}" for i in range(1, 8)]
EXPECTED_OPTIONS = ["通过", "修复", "另案决策"]
EXPECTED_BASE_COMMIT = "4bc7497fb6534f1fa3f6cbd9ab9dc115d8e420e0"
EXPECTED_DOCUMENTATION = [
    "docs/evidence/acceptance-197/ux-signoff/README.md",
    "docs/evidence/acceptance-197/ux-signoff/manifest.json",
    "docs/evidence/acceptance-197/ux-signoff/evidence-inventory.json",
    "docs/evidence/acceptance-197/README.md",
    "docs/evidence/acceptance-197/macos/README.md",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/README.md",
]
EXPECTED_JSON_FILES = [
    "docs/evidence/acceptance-197/ux-signoff/evidence-inventory.json",
    "docs/evidence/acceptance-197/macos/matrix.json",
    "docs/evidence/acceptance-197/macos/window-geometry.json",
    "docs/evidence/acceptance-197/macos/fixture/summary.json",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/artifact.json",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/run.json",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-board.json",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-calendar.json",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-table.json",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-editor.json",
]
EXPECTED_HASH_MANIFESTS = [
    "docs/evidence/acceptance-197/ux-signoff/SHA256SUMS",
    "docs/evidence/acceptance-197/macos/SHA256SUMS",
    "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/SHA256SUMS",
]
INVENTORY_PATH = PACK / "evidence-inventory.json"
EXPECTED_INVENTORY_SHA256 = "e0c31342d937b28206b7e6a0c6eb1e3b2c8422771b24fc2614adb6057d01e49a"
EXPECTED_SCREENSHOTS = {
    "WIN-BOARD": ("docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-board.png", "png", 1920, 1200),
    "WIN-CALENDAR": ("docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-calendar.png", "png", 1920, 1200),
    "WIN-TABLE": ("docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-table.png", "png", 1920, 1200),
    "WIN-EDITOR": ("docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-editor.png", "png", 1920, 1200),
    "MAC-BOARD": ("docs/evidence/acceptance-197/macos/screenshots/board.jpg", "jpeg", 2560, 1600),
    "MAC-CALENDAR": ("docs/evidence/acceptance-197/macos/screenshots/calendar.jpg", "jpeg", 2560, 1600),
    "MAC-CALENDAR-DETAILS": ("docs/evidence/acceptance-197/macos/screenshots/calendar-day-details.jpg", "jpeg", 2560, 1600),
    "MAC-TABLE": ("docs/evidence/acceptance-197/macos/screenshots/table.jpg", "jpeg", 2560, 1600),
    "MAC-EDITOR": ("docs/evidence/acceptance-197/macos/screenshots/editor.jpg", "jpeg", 2560, 1600),
}
EXPECTED_WINDOWS = {
    "evidence_commit": "48cfe2ed48d385974de4ef42c43b929a8e2b84a4",
    "evidence_run": 46997659441,
    "artifact_id": 15668373628,
    "artifact_sha256": "513589a931f167aae92a7b2d615dfb94b3089285af98fe1c09f0d39be71b1685",
    "exe_sha256": "150c69575d69c1d0a2bf2e8c687a2af5f38e2d897e89fc7a99a6f3225854b9aa",
    "post_merge_ci_commit": "43b40271ceafd4781267a93f738dd0ff33ed8282",
    "post_merge_ci_run": 47007576004,
    "post_merge_artifact_id": 15674225937,
    "post_merge_exe_sha256": "12c782b43f772bb1147f1ef715b5a2b373f84d7b7121b4d98952da78022dbd7a",
    "post_merge_ux_capture": "NOT RUN",
}
EXPECTED_MACOS = {
    "evidence_commit": "e62cea5d835244470107259a7d93a09cb0c75168",
    "source_executable_sha256": "6fd05f5d29c0a8b9b4104e6d16c124a2ac6b1542c1f1c2e3c9dfc1669df2d949",
    "unique_signed_executable_sha256": "23905b11e26d63110ae7014733754f2e66f429a38eafc5e35c7b56354ec63cc9",
}
EXPECTED_SIGNOFF_FIELDS = [
    "signer_name_or_handle",
    "signed_at_iso8601",
    "evidence_owner_or_follow_up_owner",
    "target_decision_deadline",
    "windows_exe_sha256_actually_run",
    "macos_app_executable_sha256_actually_run",
    "fixture_id_and_revision",
    "D01",
    "D02",
    "D03",
    "D04",
    "D05",
    "D06",
    "D07",
    "notes",
]
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
JPEG_SOF_MARKERS = {
    0xC0,
    0xC1,
    0xC2,
    0xC3,
    0xC5,
    0xC6,
    0xC7,
    0xC9,
    0xCA,
    0xCB,
    0xCD,
    0xCE,
    0xCF,
}


class CheckError(RuntimeError):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise CheckError(message)


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise CheckError(f"{path.relative_to(ROOT)} is not valid JSON: {exc}") from exc


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    try:
        with path.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
    except OSError as exc:
        raise CheckError(f"cannot hash {path.relative_to(ROOT)}: {exc}") from exc
    return digest.hexdigest()


def validate_hash_inventory_paths(actual_paths: list[str], expected_paths: list[str]) -> None:
    require(len(expected_paths) == len(set(expected_paths)), "expected hash inventory contains duplicate paths")
    require(len(actual_paths) == len(set(actual_paths)), "hash inventory contains duplicate paths")
    require(actual_paths == expected_paths, "hash inventory paths must match the expected file set and order")


def load_expected_inventory() -> dict[str, list[str]]:
    require(INVENTORY_PATH.is_file(), "missing expected evidence inventory")
    require(sha256(INVENTORY_PATH) == EXPECTED_INVENTORY_SHA256, "expected evidence inventory digest mismatch")
    inventory = load_json(INVENTORY_PATH)
    require(isinstance(inventory, dict), "expected evidence inventory must be a JSON object")
    require(list(inventory) == EXPECTED_HASH_MANIFESTS, "expected evidence inventory must list the required hash manifests in order")
    for manifest_path, paths in inventory.items():
        require(isinstance(paths, list) and all(isinstance(item, str) for item in paths), f"inventory for {manifest_path} must be a string list")
        validate_hash_inventory_paths(paths, paths)
    return inventory


def verify_hash_manifest(path: Path, expected_paths: list[str]) -> int:
    require(path.is_file(), f"missing hash manifest: {path.relative_to(ROOT)}")
    actual_paths: list[str] = []
    for line_number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split(maxsplit=1)
        require(len(parts) == 2, f"{path.relative_to(ROOT)}:{line_number}: invalid SHA256SUMS line")
        expected, relative = parts
        require(len(expected) == 64 and all(c in "0123456789abcdef" for c in expected), f"{path.relative_to(ROOT)}:{line_number}: invalid digest")
        relative = relative.lstrip("*")
        target = (path.parent / relative).resolve()
        require(ROOT == target or ROOT in target.parents, f"{path.relative_to(ROOT)}:{line_number}: path escapes repository")
        require(target.is_file(), f"{path.relative_to(ROOT)}:{line_number}: missing {relative}")
        actual = sha256(target)
        require(actual == expected, f"{path.relative_to(ROOT)}:{line_number}: hash mismatch for {relative}")
        actual_paths.append(relative)
    require(actual_paths, f"{path.relative_to(ROOT)} contains no hash entries")
    validate_hash_inventory_paths(actual_paths, expected_paths)
    return len(actual_paths)


def png_dimensions(path: Path) -> tuple[int, int]:
    data = path.read_bytes()
    require(len(data) >= 33 and data.startswith(PNG_SIGNATURE), f"{path.relative_to(ROOT)} is not a PNG")
    require(data[12:16] == b"IHDR", f"{path.relative_to(ROOT)} has no IHDR")
    return struct.unpack(">II", data[16:24])


def jpeg_dimensions(path: Path) -> tuple[int, int]:
    data = path.read_bytes()
    require(len(data) >= 4 and data[:2] == b"\xff\xd8" and data[-2:] == b"\xff\xd9", f"{path.relative_to(ROOT)} is not a complete JPEG")
    index = 2
    while index + 3 < len(data):
        if data[index] != 0xFF:
            index += 1
            continue
        while index < len(data) and data[index] == 0xFF:
            index += 1
        require(index < len(data), f"{path.relative_to(ROOT)} has a truncated JPEG marker")
        marker = data[index]
        index += 1
        if marker == 0xD9:
            break
        if marker in {0xD8, 0x01} or 0xD0 <= marker <= 0xD7:
            continue
        require(index + 2 <= len(data), f"{path.relative_to(ROOT)} has a truncated JPEG segment")
        length = int.from_bytes(data[index : index + 2], "big")
        require(length >= 2 and index + length <= len(data), f"{path.relative_to(ROOT)} has an invalid JPEG segment length")
        if marker in JPEG_SOF_MARKERS:
            require(length >= 7, f"{path.relative_to(ROOT)} has a truncated JPEG SOF segment")
            height = int.from_bytes(data[index + 3 : index + 5], "big")
            width = int.from_bytes(data[index + 5 : index + 7], "big")
            return width, height
        index += length
    raise CheckError(f"{path.relative_to(ROOT)} has no JPEG SOF dimensions")


def verify_screenshot_metadata(path: Path) -> int:
    require(path.is_file(), f"missing screenshot metadata: {path.relative_to(ROOT)}")
    with path.open("r", encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle, delimiter="\t"))
    require(len(rows) == 12, f"{path.relative_to(ROOT)} must contain 12 screenshot rows")
    seen: set[str] = set()
    for row in rows:
        relative = (path.parent / row["file"]).resolve()
        require(ROOT == relative or ROOT in relative.parents, f"{path.relative_to(ROOT)} contains escaped path")
        require(relative.is_file(), f"missing metadata screenshot {row['file']}")
        require(row["file"] not in seen, f"duplicate screenshot metadata {row['file']}")
        seen.add(row["file"])
        width, height = jpeg_dimensions(relative)
        require(f"{width}x{height}" == row["pixels"], f"{row['file']} dimensions differ from metadata")
        require(sha256(relative) == row["sha256"], f"{row['file']} hash differs from metadata")
    return len(rows)


def validate_boundaries(manifest: dict[str, Any]) -> None:
    require(manifest.get("issue") == 197, "manifest issue must be 197")
    require(manifest.get("pack_status") == "human_signoff_not_run", "pack status must remain human_signoff_not_run")
    require(manifest.get("human_signoff") == "NOT RUN", "human signoff must remain NOT RUN before signature")
    require(manifest.get("issue_status") == {"197": "Open / Blocked", "194": "Open / Blocked"}, "Issue statuses must remain Open / Blocked")
    require(manifest.get("base", {}).get("origin_main_commit") == EXPECTED_BASE_COMMIT, "decision-pack base commit mismatch")
    require(manifest.get("release_decision", {}).get("issue") == 173, "Windows release decision must reference #173")
    require(manifest.get("release_decision", {}).get("channel") == "Preview-only", "Windows release decision must remain Preview-only")
    require(manifest.get("release_decision", {}).get("stable") is False, "Windows must not be marked Stable")
    require(manifest.get("same_fixture_human_run_required") is True, "same fixture human run must be required")


def validate_reference_lists(manifest: dict[str, Any]) -> None:
    require(manifest.get("documentation") == EXPECTED_DOCUMENTATION, "documentation references must match the required set")
    require(manifest.get("json_files") == EXPECTED_JSON_FILES, "JSON references must match the required set")
    require(manifest.get("hash_manifests") == EXPECTED_HASH_MANIFESTS, "hash manifests must match the required set")


def validate_screenshot_mapping(screenshots: list[dict[str, Any]]) -> None:
    require([shot.get("id") for shot in screenshots] == list(EXPECTED_SCREENSHOTS), "screenshot IDs must match the required nine in order")
    require(len({shot.get("path") for shot in screenshots}) == len(screenshots), "selected screenshot paths must be unique")
    for shot in screenshots:
        shot_id = shot["id"]
        expected_path, expected_format, expected_width, expected_height = EXPECTED_SCREENSHOTS[shot_id]
        require(shot.get("path") == expected_path, f"{shot_id} path mismatch")
        require(shot.get("format") == expected_format, f"{shot_id} format mismatch")
        require((shot.get("width"), shot.get("height")) == (expected_width, expected_height), f"{shot_id} declared dimensions mismatch")


def validate_provenance(manifest: dict[str, Any]) -> None:
    windows = manifest["windows"]
    for key, expected in EXPECTED_WINDOWS.items():
        require(windows.get(key) == expected, f"Windows provenance mismatch for {key}")
    macos = manifest["macos"]
    for key, expected in EXPECTED_MACOS.items():
        require(macos.get(key) == expected, f"macOS provenance mismatch for {key}")


def validate_human_signoff_fields(record: dict[str, Any]) -> None:
    require(record.get("required") is True, "human sign-off record must be required")
    require(record.get("all_decision_options") == EXPECTED_OPTIONS, "human sign-off options mismatch")
    require(record.get("fields") == EXPECTED_SIGNOFF_FIELDS, "human sign-off fields must match the required signer, artifact, fixture, decision, and time fields")


def main() -> int:
    manifest = load_json(MANIFEST_PATH)
    validate_boundaries(manifest)
    validate_reference_lists(manifest)
    for relative in EXPECTED_DOCUMENTATION:
        require((ROOT / relative).is_file(), f"missing required document {relative}")

    require(manifest.get("json_files") == EXPECTED_JSON_FILES, "JSON references must match the required set")
    json_count = 0
    for relative in EXPECTED_JSON_FILES:
        load_json(ROOT / relative)
        json_count += 1

    require(manifest.get("hash_manifests") == EXPECTED_HASH_MANIFESTS, "hash manifests must match the required set")
    expected_inventory = load_expected_inventory()
    hash_entries = 0
    for relative in EXPECTED_HASH_MANIFESTS:
        hash_entries += verify_hash_manifest(ROOT / relative, expected_inventory[relative])

    decisions = manifest.get("decisions", [])
    require([item.get("id") for item in decisions] == EXPECTED_DECISIONS, "decision IDs must be D01 through D07 in order")
    for item in decisions:
        require(item.get("platforms") == ["Windows", "macOS"], f"{item['id']} must cover Windows and macOS")
        require(item.get("options") == EXPECTED_OPTIONS, f"{item['id']} must offer exactly the three sign-off options")
        require(item.get("status") == "pending_human", f"{item['id']} must remain pending_human")
        require(bool(item.get("auto_conclusion_allowed")), f"{item['id']} lacks automatic-conclusion boundary")
        require(bool(item.get("human_question")), f"{item['id']} lacks human question")

    screenshots = manifest.get("screenshots", [])
    validate_screenshot_mapping(screenshots)
    for shot in screenshots:
        path = ROOT / shot["path"]
        require(path.is_file(), f"missing selected screenshot {shot['path']}")
        if shot["format"] == "png":
            dimensions = png_dimensions(path)
        elif shot["format"] == "jpeg":
            dimensions = jpeg_dimensions(path)
        else:
            raise CheckError(f"{shot['id']} has unsupported format {shot['format']}")
        require(dimensions == (shot["width"], shot["height"]), f"{shot['id']} dimensions mismatch")
        require(sha256(path) == shot["sha256"], f"{shot['id']} hash mismatch")

    require(verify_screenshot_metadata(ROOT / "docs/evidence/acceptance-197/macos/screenshot-metadata.tsv") == 12, "macOS screenshot metadata must validate 12 rows")

    validate_provenance(manifest)
    windows = manifest["windows"]
    artifact = load_json(ROOT / "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/artifact.json")
    run = load_json(ROOT / "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/run.json")
    require(artifact["id"] == windows["artifact_id"], "Windows artifact ID mismatch")
    require(artifact["digest"] == f"sha256:{windows['artifact_sha256']}", "Windows artifact digest mismatch")
    require(artifact["workflow_run"]["id"] == windows["evidence_run"], "Windows artifact run ID mismatch")
    require(artifact["workflow_run"]["head_sha"] == windows["evidence_commit"], "Windows artifact commit mismatch")
    require(run["headSha"] == windows["evidence_commit"] and run["conclusion"] == "success", "Windows run provenance mismatch")
    for name in ("board", "calendar", "table", "editor"):
        metadata = load_json(ROOT / f"docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/k196r279-{name}.json")
        require(metadata["appSHA256"] == windows["exe_sha256"], f"Windows {name} EXE hash mismatch")
        require(metadata["displayScale"] == 150 and metadata["dpi"] == 144, f"Windows {name} scale metadata mismatch")
        require(metadata["clientDip"] == [1280, 800], f"Windows {name} client DIP mismatch")
        require(metadata["clientInWorkArea"] is True and metadata["foreground"] is True, f"Windows {name} capture is not foreground/in-work-area")

    macos = manifest["macos"]
    environment: dict[str, str] = {}
    for line in (ROOT / "docs/evidence/acceptance-197/macos/environment.txt").read_text(encoding="utf-8").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            environment[key] = value
    require(environment.get("repository_commit") == macos["evidence_commit"], "macOS evidence commit mismatch")
    require(environment.get("source_executable_sha256") == macos["source_executable_sha256"], "macOS source executable hash mismatch")
    require(environment.get("unique_executable_sha256") == macos["unique_signed_executable_sha256"], "macOS unique executable hash mismatch")
    matrix = load_json(ROOT / "docs/evidence/acceptance-197/macos/matrix.json")
    require(matrix.get("human_ux_signoff") == "not_run" and matrix.get("overall") == "blocked", "macOS matrix must remain blocked with human sign-off not run")
    require(matrix.get("checks", [{}])[0].get("status") == "observed", "macOS matrix observed checks missing")

    record = manifest.get("human_signoff_record", {})
    validate_human_signoff_fields(record)

    readme = README_PATH.read_text(encoding="utf-8")
    for marker in ("human_signoff = NOT RUN", "Open / Blocked", "Preview-only", "AI、CUA、AX、截图、CI", "scripts/check_ux_signoff.py"):
        require(marker in readme, f"README lacks boundary marker: {marker}")
    for decision_id in EXPECTED_DECISIONS:
        require(decision_id in readme, f"README lacks {decision_id}")
    for relative in [README_PATH, MANIFEST_PATH]:
        text = relative.read_text(encoding="utf-8")
        require("/Users/" not in text and "/var/folders/" not in text, f"{relative.relative_to(ROOT)} contains a machine-specific absolute path")

    print(f"UX sign-off pack: {len(decisions)} pending human decisions")
    print(f"UX sign-off pack: {json_count} JSON files parsed")
    print(f"UX sign-off pack: {hash_entries} SHA-256 manifest entries verified")
    print(f"UX sign-off pack: {len(screenshots)} selected screenshots and 12 mac metadata images verified")
    print("UX sign-off pack: human sign-off NOT RUN; #197/#194 Open/Blocked; Windows Preview-only")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except CheckError as exc:
        print(f"UX sign-off validation failed: {exc}", file=sys.stderr)
        raise SystemExit(1)
