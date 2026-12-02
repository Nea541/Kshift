#!/usr/bin/env python3
"""Validate platform-system classification, UI exceptions and adapter utilities.

This checker is intentionally separate from the central capability and UI
catalog gates. It owns the platform/shell classification manifest introduced by
Issue #257. Integration into R0/workflow is deferred to #247.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
from pathlib import Path
from typing import Any, Iterable

ROOT = Path(__file__).resolve().parent.parent
MANIFEST_PATH = Path("capabilities/platform-capabilities.v1.json")
SCHEMA_PATH = Path("schemas/platform-capabilities.schema.json")
UI_EXCEPTIONS_PATH = Path("capabilities/ui-exceptions.v1.json")

PLATFORM_IDS = {"shared-swiftui", "windows-gpui"}
CLASSIFICATIONS = {
    "platform_system",
    "local_preference",
    "future_capability",
    "not_applicable",
}
SURFACE_ROLES = {"product_ui", "runtime", "adapter", "config", "absent_review"}
EXCEPTION_KINDS = {"ephemeral", "local_preference", "platform_system"}

PLATFORM_ROOTS = {
    "shared-swiftui": (
        "Sources/KshiftUI",
        "Sources/KshiftCore",
        "Sources/KshiftPresentation",
        "Sources/KshiftAppKitAdapter",
        "Sources/KshiftUIKitAdapter",
        "Sources/KshiftFFI",
        "Apps/KshiftMacOS",
        "Apps/KshiftIOS",
        "Apps/KshiftIOSUITests",
    ),
    "windows-gpui": (
        "crates/kshift-windows-gpui",
        "crates/kshift-windows",
    ),
}

REQUIRED_ITEM_IDS = {
    "platform.shared.app-update",
    "platform.shared.installer-handoff",
    "platform.shared.release-notes",
    "platform.shared.accessibility-settings",
    "platform.shared.report-print-export",
    "platform.shared.github-authorization-handoff",
    "platform.shared.github-operation-handoff",
    "platform.shared.source-reader-handoff",
    "platform.shared.schedule-layout",
    "platform.shared.work-list-preferences",
    "platform.shared.interactive-auth",
    "platform.windows.project-management",
    "platform.windows.task-commands",
    "platform.windows.github",
    "platform.windows.plan-depth",
    "platform.windows.settings-update",
    "platform.windows.auth-session",
    "platform.windows.schedule-layout",
    "platform.windows.view-preferences",
}
REQUIRED_ADAPTER_UTILITY_IDS = {
    "auth.token.update",
    "auth.token.clear",
    "auth.session.bootstrap.shared",
    "auth.session.bootstrap.windows",
}
REQUIRED_EXCEPTION_IDS = {
    "ui.shared.accessibility-overrides",
    "ui.shared.filter-popover",
    "ui.shared.theme-tokens",
    "ui.shared.app-update",
    "ui.shared.installer-handoff",
    "ui.shared.release-notes",
    "ui.shared.accessibility-settings",
    "ui.shared.report-print-export",
    "ui.shared.github-authorization-handoff",
    "ui.shared.github-operation-handoff",
    "ui.shared.source-reader-handoff",
    "ui.shared.schedule-layout",
    "ui.shared.work-list-preferences",
    "ui.windows.schedule-layout",
    "ui.windows.view-preferences",
}

# These markers are not allowed in a UI-only exception. Network and file
# access are included because the exception must not hide a missing business
# or transport boundary.
FORBIDDEN_UI_ONLY_MARKERS = (
    "URLSession",
    "URLRequest",
    "KshiftClient",
    "kshift_client",
    "kshift-client",
    "GRPC",
    "NIO",
    "Postgres",
    "SQLKit",
    "SwiftProtobuf",
    "tonic::",
    "sqlx",
    "postgres://",
    "execute_plan_depth_command",
    "UserDefaults",
    "FileManager",
    "std::fs",
    "fs::",
    "PathBuf",
    "executeCommand",
    "execute_command",
    "CommandEnvelope",
    "TaskCommand",
    "model.saveTask",
    "model.setStatus",
    "model.moveTask",
    "model.deleteTask",
    "model.execute",
    "client.execute",
    "update_command_json",
    "toggleDone",
    "setStatusForSelection",
    "reassignBoardTask",
    "moveScheduleTask",
    "resizeScheduleTask",
)
BUSINESS_HELPER_MARKERS = (
    "executeCommand",
    "execute_command",
    "CommandEnvelope",
    "TaskCommand",
    "model.saveTask",
    "model.setStatus",
    "model.moveTask",
    "model.deleteTask",
    "model.execute",
    "client.execute",
    "update_command_json",
    "toggleDone",
    "setStatusForSelection",
    "reassignBoardTask",
    "moveScheduleTask",
    "resizeScheduleTask",
)


class ValidationError(ValueError):
    """Raised when the platform capability manifest is invalid."""


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise ValidationError(message)


def _load_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValidationError(f"cannot read {path}: {error}") from error
    _require(isinstance(value, dict), f"{path}: expected a JSON object")
    return value


def _parse_date(value: Any, path: str) -> dt.date:
    _require(isinstance(value, str), f"{path} must be YYYY-MM-DD")
    try:
        return dt.date.fromisoformat(value)
    except ValueError as error:
        raise ValidationError(f"{path} must be YYYY-MM-DD") from error


def _resolve_path(root: Path, relative: Any, path: str) -> Path:
    _require(isinstance(relative, str) and relative, f"{path} must be a non-empty relative path")
    candidate = Path(relative)
    _require(not candidate.is_absolute(), f"{path} must be relative")
    resolved = (root / candidate).resolve()
    _require(resolved.is_relative_to(root.resolve()), f"{path} escapes repository root: {relative}")
    _require(resolved.exists() and resolved.is_file(), f"{path} does not exist: {relative}")
    return resolved


def _is_under(path: Path, roots: Iterable[Path]) -> bool:
    return any(path.is_relative_to(root.resolve()) for root in roots)


def _platform_roots(root: Path, platform: str) -> tuple[Path, ...]:
    return tuple((root / item).resolve() for item in PLATFORM_ROOTS[platform])


def _check_review_window(
    updated: dt.date,
    item_id: str,
    review_by_value: Any,
    today: dt.date,
) -> None:
    review_by = _parse_date(review_by_value, f"{item_id}.review_by")
    _require(review_by >= today, f"{item_id}: review_by is expired")
    _require(
        review_by >= updated and (review_by - updated).days <= 180,
        f"{item_id}: review_by must be within 180 days of updated",
    )


def _check_markers(source_text: str, markers: Iterable[str], label: str) -> None:
    found = [marker for marker in markers if marker in source_text]
    _require(not found, f"{label} contains forbidden markers: {found}")


def _validate_source_ref(
    root: Path,
    platform: str,
    item_id: str,
    index: int,
    source_ref: Any,
    *,
    allow_absent_marker: bool,
) -> Path:
    _require(isinstance(source_ref, dict), f"{item_id}.surfaces[{index}] must be an object")
    source = source_ref.get("source")
    role = source_ref.get("role")
    marker = source_ref.get("marker")
    _require(role in SURFACE_ROLES, f"{item_id}.surfaces[{index}]: invalid role")
    path = _resolve_path(root, source, f"{item_id}.surfaces[{index}].source")
    _require(
        _is_under(path, _platform_roots(root, platform)),
        f"{item_id}.surfaces[{index}]: source is outside {platform} roots",
    )
    if allow_absent_marker and role == "absent_review":
        _require(marker is None, f"{item_id}.surfaces[{index}]: absent_review marker must be null")
    else:
        _require(isinstance(marker, str) and marker, f"{item_id}.surfaces[{index}]: marker required")
        _require(marker in path.read_text(encoding="utf-8"), f"{item_id}.surfaces[{index}]: marker not found")
    return path


def _exception_index(exceptions: dict[str, Any]) -> dict[str, dict[str, Any]]:
    items = exceptions.get("items")
    _require(isinstance(items, list), "ui-exceptions.items must be an array")
    index: dict[str, dict[str, Any]] = {}
    for item in items:
        _require(isinstance(item, dict), "ui-exceptions item must be an object")
        exception_id = item.get("id")
        _require(isinstance(exception_id, str) and exception_id, "UI exception id required")
        _require(exception_id not in index, f"duplicate UI exception {exception_id}")
        index[exception_id] = item
    return index


def validate_exceptions(root: Path, exceptions: dict[str, Any], today: dt.date) -> dict[str, dict[str, Any]]:
    _require(exceptions.get("schema_version") == 1, "ui-exceptions.schema_version must be 1")
    updated = _parse_date(exceptions.get("updated"), "ui-exceptions.updated")
    _require(updated <= today, "ui-exceptions.updated cannot be in the future")
    index = _exception_index(exceptions)
    for exception_id, item in index.items():
        _require(item.get("kind") in EXCEPTION_KINDS, f"{exception_id}: invalid kind")
        surface = _resolve_path(root, item.get("surface"), f"{exception_id}.surface")
        _require(
            _is_under(surface, _platform_roots(root, item.get("platform")))
            if item.get("platform") in PLATFORM_IDS
            else False,
            f"{exception_id}: surface is outside platform roots",
        )
        _check_markers(
            surface.read_text(encoding="utf-8"),
            FORBIDDEN_UI_ONLY_MARKERS,
            f"{exception_id}: UI-only exception",
        )
        _require(
            item.get("contains_business_state") is False,
            f"{exception_id}: UI-only exceptions must not contain business state",
        )
        reason = item.get("reason")
        _require(isinstance(reason, str) and len(reason) >= 20, f"{exception_id}: reason required")
        owner = item.get("owner")
        _require(isinstance(owner, str) and re.fullmatch(r"@[A-Za-z0-9-]+", owner), f"{exception_id}: owner required")
        verification = item.get("verification")
        _require(isinstance(verification, str) and verification, f"{exception_id}: verification required")
        _check_review_window(updated, exception_id, item.get("review_by"), today)
    missing = sorted(REQUIRED_EXCEPTION_IDS - set(index))
    _require(not missing, f"required UI exceptions missing: {missing}")
    return index


def validate_manifest(
    root: Path,
    manifest: dict[str, Any],
    exceptions: dict[str, Any],
    today: dt.date,
) -> tuple[int, int, int]:
    _require(manifest.get("schema_version") == 1, "platform manifest schema_version must be 1")
    updated = _parse_date(manifest.get("updated"), "platform manifest updated")
    _require(updated <= today, "platform manifest updated cannot be in the future")
    exception_index = validate_exceptions(root, exceptions, today)

    items = manifest.get("items")
    _require(isinstance(items, list) and items, "platform manifest items must be a non-empty array")
    item_ids: set[str] = set()
    excluded_paths = {
        str(item.get("surface"))
        for item in manifest.get("excluded_product_surfaces", [])
        if isinstance(item, dict)
    }
    for index, item in enumerate(items):
        _require(isinstance(item, dict), f"items[{index}] must be an object")
        item_id = item.get("id")
        _require(isinstance(item_id, str) and re.fullmatch(r"platform\.[a-z0-9_.-]+", item_id), f"items[{index}]: invalid id")
        _require(item_id not in item_ids, f"duplicate platform item {item_id}")
        item_ids.add(item_id)
        platform = item.get("platform")
        _require(platform in PLATFORM_IDS, f"{item_id}: invalid platform")
        classification = item.get("classification")
        _require(classification in CLASSIFICATIONS, f"{item_id}: invalid classification")
        summary = item.get("summary")
        _require(isinstance(summary, str) and len(summary) >= 20, f"{item_id}: summary required")
        owner = item.get("owner")
        _require(isinstance(owner, str) and re.fullmatch(r"@[A-Za-z0-9-]+", owner), f"{item_id}: owner required")
        reason = item.get("reason")
        _require(isinstance(reason, str) and len(reason) >= 20, f"{item_id}: reason required")
        verification = item.get("verification")
        _require(isinstance(verification, str) and verification, f"{item_id}: verification required")
        _check_review_window(updated, item_id, item.get("review_by"), today)
        surfaces = item.get("surfaces")
        _require(isinstance(surfaces, list) and surfaces, f"{item_id}: surfaces required")
        for surface_index, source_ref in enumerate(surfaces):
            _validate_source_ref(
                root,
                platform,
                item_id,
                surface_index,
                source_ref,
                allow_absent_marker=classification == "not_applicable",
            )
        if classification in {"platform_system", "local_preference"}:
            ui_surface = item.get("ui_surface")
            exception_id = item.get("exception_id")
            _require(isinstance(ui_surface, str) and ui_surface, f"{item_id}: ui_surface required")
            _require(isinstance(exception_id, str) and exception_id, f"{item_id}: exception_id required")
            _require(exception_id in exception_index, f"{item_id}: unknown exception_id {exception_id}")
            exception = exception_index[exception_id]
            _require(exception.get("surface") == ui_surface, f"{item_id}: exception surface does not match ui_surface")
            _require(exception.get("platform") == platform, f"{item_id}: exception platform mismatch")
            _require(exception.get("kind") == classification, f"{item_id}: exception kind mismatch")
            ui_path = _resolve_path(root, ui_surface, f"{item_id}.ui_surface")
            _require(_is_under(ui_path, _platform_roots(root, platform)), f"{item_id}: ui_surface outside platform roots")
            _check_markers(ui_path.read_text(encoding="utf-8"), FORBIDDEN_UI_ONLY_MARKERS, f"{item_id}: ui_surface")
            _require(ui_surface not in excluded_paths, f"{item_id}: debug/evidence harness cannot be product surface")
        else:
            _require("target" in item and isinstance(item.get("target"), str) and item.get("target"), f"{item_id}: target required")
            _require("exception_id" not in item, f"{item_id}: non-exception item cannot have exception_id")

    missing_items = sorted(REQUIRED_ITEM_IDS - item_ids)
    _require(not missing_items, f"required platform items missing: {missing_items}")

    utilities = manifest.get("adapter_utilities")
    _require(isinstance(utilities, list) and utilities, "adapter_utilities must be a non-empty array")
    utility_ids: set[str] = set()
    for index, utility in enumerate(utilities):
        _require(isinstance(utility, dict), f"adapter_utilities[{index}] must be an object")
        utility_id = utility.get("id")
        _require(isinstance(utility_id, str) and re.fullmatch(r"[a-z0-9_.-]+", utility_id), f"adapter_utilities[{index}]: invalid id")
        _require(utility_id not in utility_ids, f"duplicate adapter utility {utility_id}")
        utility_ids.add(utility_id)
        _require(utility.get("kind") == "local_utility", f"{utility_id}: kind must be local_utility")
        _require(utility.get("product_surface") is False, f"{utility_id}: product_surface must be false")
        platform = utility.get("platform")
        _require(platform in PLATFORM_IDS, f"{utility_id}: invalid platform")
        _require(isinstance(utility.get("summary"), str) and len(utility.get("summary")) >= 20, f"{utility_id}: summary required")
        _require(isinstance(utility.get("owner"), str) and utility.get("owner").startswith("@"), f"{utility_id}: owner required")
        _require(isinstance(utility.get("reason"), str) and len(utility.get("reason")) >= 20, f"{utility_id}: reason required")
        _require(isinstance(utility.get("verification"), str) and utility.get("verification"), f"{utility_id}: verification required")
        _check_review_window(updated, utility_id, utility.get("review_by"), today)
        _require(isinstance(utility.get("surfaces"), list) and utility.get("surfaces"), f"{utility_id}: surfaces required")
        for surface_index, source_ref in enumerate(utility["surfaces"]):
            # Utility adapters may live beside unrelated business dispatch code.
            # Their marker is checked by _validate_source_ref; the no-business
            # rule is enforced on product UI surfaces and UI-only exceptions.
            _validate_source_ref(root, platform, utility_id, surface_index, source_ref, allow_absent_marker=False)
    missing_utilities = sorted(REQUIRED_ADAPTER_UTILITY_IDS - utility_ids)
    _require(not missing_utilities, f"required adapter utilities missing: {missing_utilities}")

    excluded = manifest.get("excluded_product_surfaces")
    _require(isinstance(excluded, list) and excluded, "excluded_product_surfaces must be a non-empty array")
    excluded_ids: set[str] = set()
    for index, item in enumerate(excluded):
        _require(isinstance(item, dict), f"excluded_product_surfaces[{index}] must be an object")
        excluded_id = item.get("id")
        _require(isinstance(excluded_id, str) and excluded_id, f"excluded_product_surfaces[{index}]: id required")
        _require(excluded_id not in excluded_ids, f"duplicate excluded surface {excluded_id}")
        excluded_ids.add(excluded_id)
        platform = item.get("platform")
        _require(platform in PLATFORM_IDS, f"{excluded_id}: invalid platform")
        path = _resolve_path(root, item.get("surface"), f"{excluded_id}.surface")
        _require(_is_under(path, _platform_roots(root, platform)), f"{excluded_id}: surface outside platform roots")
        marker = item.get("marker")
        _require(isinstance(marker, str) and marker and marker in path.read_text(encoding="utf-8"), f"{excluded_id}: marker not found")
        _require(isinstance(item.get("reason"), str) and len(item.get("reason")) >= 20, f"{excluded_id}: reason required")
        _require(isinstance(item.get("owner"), str) and item.get("owner").startswith("@"), f"{excluded_id}: owner required")
        _require(isinstance(item.get("verification"), str) and item.get("verification"), f"{excluded_id}: verification required")
        _check_review_window(updated, excluded_id, item.get("review_by"), today)

    # A harness path must not be reused as a product or exception surface.
    product_paths = set()
    for item in items:
        if isinstance(item.get("ui_surface"), str):
            product_paths.add(item["ui_surface"])
        for source_ref in item.get("surfaces", []):
            if isinstance(source_ref, dict) and isinstance(source_ref.get("source"), str):
                product_paths.add(source_ref["source"])
    for exception in exception_index.values():
        product_paths.add(exception.get("surface"))
    overlap = sorted(excluded_paths & product_paths)
    _require(not overlap, f"debug/evidence harnesses cannot be product surfaces: {overlap}")

    return len(items), len(utilities), len(exception_index)


def validate_repository(
    root: Path = ROOT,
    *,
    manifest_path: Path = MANIFEST_PATH,
    exceptions_path: Path = UI_EXCEPTIONS_PATH,
    today: dt.date | None = None,
) -> tuple[int, int, int]:
    root = root.resolve()
    today = today or dt.date.today()
    manifest = _load_json(root / manifest_path)
    exceptions = _load_json(root / exceptions_path)
    return validate_manifest(root, manifest, exceptions, today)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--manifest", type=Path, default=MANIFEST_PATH)
    parser.add_argument("--ui-exceptions", type=Path, default=UI_EXCEPTIONS_PATH)
    parser.add_argument("--today", type=dt.date.fromisoformat)
    args = parser.parse_args(argv)
    try:
        item_count, utility_count, exception_count = validate_repository(
            args.root,
            manifest_path=args.manifest,
            exceptions_path=args.ui_exceptions,
            today=args.today,
        )
    except (ValidationError, OSError) as error:
        print(f"Platform capability check failed: {error}", file=sys.stderr)
        return 1
    print(
        "Platform capability check passed: "
        f"{item_count} classified surfaces, {utility_count} adapter utilities, "
        f"{exception_count} UI exceptions."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
