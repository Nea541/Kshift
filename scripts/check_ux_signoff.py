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


def verify_hash_manifest(path: Path) -> int:
    require(path.is_file(), f"missing hash manifest: {path.relative_to(ROOT)}")
    count = 0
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
        count += 1
    require(count > 0, f"{path.relative_to(ROOT)} contains no hash entries")
    return count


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


def main() -> int:
    manifest = load_json(MANIFEST_PATH)
    require(manifest.get("issue") == 197, "manifest issue must be 197")
    require(manifest.get("pack_status") == "human_signoff_not_run", "pack status must remain human_signoff_not_run")
    require(manifest.get("human_signoff") == "NOT RUN", "human signoff must remain NOT RUN before signature")
    require(manifest.get("issue_status") == {"197": "Open / Blocked", "194": "Open / Blocked"}, "Issue statuses must remain Open / Blocked")
    require(manifest.get("release_decision", {}).get("channel") == "Preview-only", "Windows release decision must remain Preview-only")
    require(manifest.get("release_decision", {}).get("stable") is False, "Windows must not be marked Stable")
    require(manifest.get("same_fixture_human_run_required") is True, "same fixture human run must be required")

    for relative in manifest.get("documentation", []):
        require((ROOT / relative).is_file(), f"missing required document {relative}")

    json_count = 0
    for relative in manifest.get("json_files", []):
        load_json(ROOT / relative)
        json_count += 1

    hash_entries = 0
    for relative in manifest.get("hash_manifests", []):
        hash_entries += verify_hash_manifest(ROOT / relative)

    decisions = manifest.get("decisions", [])
    require([item.get("id") for item in decisions] == EXPECTED_DECISIONS, "decision IDs must be D01 through D07 in order")
    for item in decisions:
        require(item.get("platforms") == ["Windows", "macOS"], f"{item['id']} must cover Windows and macOS")
        require(item.get("options") == EXPECTED_OPTIONS, f"{item['id']} must offer exactly the three sign-off options")
        require(item.get("status") == "pending_human", f"{item['id']} must remain pending_human")
        require(bool(item.get("auto_conclusion_allowed")), f"{item['id']} lacks automatic-conclusion boundary")
        require(bool(item.get("human_question")), f"{item['id']} lacks human question")

    screenshots = manifest.get("screenshots", [])
    require(len(screenshots) == 9, "manifest must pin nine selected screenshots")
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

    windows = manifest["windows"]
    artifact = load_json(ROOT / "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/artifact.json")
    run = load_json(ROOT / "docs/evidence/windows-views/2026-12-03-utm-win11-48cfe2e/run.json")
    require(artifact["id"] == windows["artifact_id"], "Windows artifact ID mismatch")
    require(artifact["digest"] == f"sha256:{windows['artifact_sha256']}", "Windows artifact digest mismatch")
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
    require(record.get("required") is True, "human sign-off record must be required")
    require(record.get("all_decision_options") == EXPECTED_OPTIONS, "human sign-off options mismatch")
    for field in ("windows_exe_sha256_actually_run", "macos_app_executable_sha256_actually_run", "fixture_id_and_revision"):
        require(field in record.get("fields", []), f"human sign-off record lacks {field}")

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
