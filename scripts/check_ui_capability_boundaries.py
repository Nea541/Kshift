#!/usr/bin/env python3
"""Validate UI capability mappings, platform boundaries and UI-only exceptions."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
from pathlib import Path
from typing import Any, Iterable

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 fallback for local developer shells.
    import tomli as tomllib  # type: ignore[no-redef]

ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = Path("capabilities/catalog.v1.json")
UI_MAP_PATH = Path("capabilities/ui-map.v1.json")
UI_EXCEPTIONS_PATH = Path("capabilities/ui-exceptions.v1.json")
ACTIVE_UI_STATES = {"active", "derived"}
EXCEPTION_KINDS = {"ephemeral", "local_preference", "platform_system"}
PLATFORM_TARGETS = {
    "shared-swiftui": {"macOS", "iOS"},
    "windows-gpui": {"Windows"},
}
REQUIRED_DEPENDENCY_POLICIES = (
    "forbidden_swift_imports",
    "forbidden_swift_source_patterns",
    "forbidden_rust_modules",
    "forbidden_rust_source_patterns",
    "forbidden_cargo_dependencies",
)
REQUIRED_POLICY_TOKENS = {
    "shared-swiftui": {
        "forbidden_swift_imports": {
            "KshiftClient",
            "CKshiftFFI",
            "GRPC",
            "NIO",
            "Network",
            "FoundationNetworking",
            "PostgresNIO",
            "SQLKit",
            "SwiftProtobuf",
        },
        "forbidden_swift_source_patterns": {
            "KSHIFT_DATABASE_URL",
            "URLRequest",
            "URLRequest(",
            "URLSession",
            "import KshiftClient",
            "postgres://",
        },
        "forbidden_rust_modules": set(),
        "forbidden_rust_source_patterns": set(),
        "forbidden_cargo_dependencies": set(),
    },
    "windows-gpui": {
        "forbidden_swift_imports": set(),
        "forbidden_swift_source_patterns": set(),
        "forbidden_rust_modules": {
            "kshift_client",
            "kshift_server",
            "kshift_store",
            "tonic",
            "hyper",
            "reqwest",
            "sqlx",
            "postgres",
            "tokio_postgres",
        },
        "forbidden_rust_source_patterns": {
            "KSHIFT_DATABASE_URL",
            "execute_plan_depth_command",
            "http://",
            "https://",
            "postgres://",
        },
        "forbidden_cargo_dependencies": {
            "kshift-client",
            "kshift-server",
            "kshift-store",
            "tonic",
            "hyper",
            "reqwest",
            "sqlx",
            "postgres",
            "tokio-postgres",
        },
    },
}
SWIFT_COMMAND_PATTERNS = {
    "task.create": (re.compile(r"\.create\s*\("),),
    "task.delete": (re.compile(r"\.delete\s*\(\s*taskID\s*:"),),
    "task.batch_update": (re.compile(r"\.setStatus\s*\("),),
    "task.update": (
        re.compile(r"\.update\s*\("),
        re.compile(r"\.move\s*\("),
        re.compile(r"\.reassign\s*\("),
    ),
}
EXCEPTION_FORBIDDEN_MARKERS = (
    "URLSession",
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
ADAPTER_BRANCH_MARKERS = {
    "swiftui.task.create": {"case let .create(value):"},
    "swiftui.task.delete": {"case let .delete(taskID, expectedTaskVersion):"},
    "swiftui.task.batch_update": {"private func executeBatchStatus"},
    "swiftui.task.update.editor": {"case let .update(value):"},
    "swiftui.task.update.e2e-conflict": {"case let .update(value):"},
    "swiftui.task.update.move": {
        "case let .move(value):",
        "case let .reassign(task, assigneeIDs):",
    },
}
WRITE_ADAPTER_REQUIRED_SOURCES = {
    "Sources/KshiftCore/RustClient.swift",
    "crates/kshift-ffi/src/command.rs",
}
GITHUB_WRITE_ADAPTER_REQUIRED_SOURCES = {
    "Sources/KshiftCore/RustClient.swift",
    "crates/kshift-ffi/src/github.rs",
}
WORKFLOW_WRITE_ADAPTER_REQUIRED_SOURCES = {
    "Apps/KshiftMacOS/KshiftMacOSApp.swift",
    "Sources/KshiftCore/Workflow/RustWorkflowCockpit.swift",
    "Sources/KshiftFFI/KshiftRustClient.swift",
    "crates/kshift-ffi/src/workflow.rs",
}
FFI_COMMAND_VARIANTS = {"create_task", "update_task", "delete_task", "batch_update_tasks"}


class ValidationError(ValueError):
    """Raised when UI capability governance is inconsistent."""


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


def _resolve_inside(root: Path, relative: str, path: str) -> Path:
    _require(isinstance(relative, str) and relative, f"{path} must be a non-empty relative path")
    candidate = Path(relative)
    _require(not candidate.is_absolute(), f"{path} must be relative")
    resolved = (root / candidate).resolve()
    _require(
        resolved.is_relative_to(root.resolve()),
        f"{path} escapes repository root: {relative}",
    )
    return resolved


def _is_under(path: Path, roots: Iterable[Path]) -> bool:
    return any(path.is_relative_to(root.resolve()) for root in roots)


def _iter_files(root: Path, suffixes: set[str]) -> Iterable[Path]:
    if not root.exists():
        return
    for path in root.rglob("*"):
        if path.is_file() and path.suffix in suffixes:
            yield path


def _cargo_dependency_names(path: Path) -> set[str]:
    try:
        document = tomllib.loads(path.read_text(encoding="utf-8"))
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise ValidationError(f"cannot parse {path}: {error}") from error
    names: set[str] = set()

    def collect(table: Any) -> None:
        if isinstance(table, dict):
            for key, value in table.items():
                names.add(str(key))
                if isinstance(value, dict) and isinstance(value.get("package"), str):
                    names.add(value["package"])

    for key in ("dependencies", "dev-dependencies", "build-dependencies"):
        collect(document.get(key))
    workspace = document.get("workspace")
    if isinstance(workspace, dict):
        collect(workspace.get("dependencies"))
    for target in (document.get("target") or {}).values():
        if not isinstance(target, dict):
            continue
        for key in ("dependencies", "dev-dependencies", "build-dependencies"):
            collect(target.get(key))
    return names


def validate_platforms(root: Path, ui_map: dict[str, Any]) -> dict[str, dict[str, Any]]:
    platforms = ui_map.get("platforms")
    _require(isinstance(platforms, list) and platforms, "ui-map.platforms must be non-empty")
    _require(len(platforms) == 2, "ui-map.platforms must contain exactly two fixed platforms")
    by_id: dict[str, dict[str, Any]] = {}
    for index, platform in enumerate(platforms):
        _require(isinstance(platform, dict), f"ui-map.platforms[{index}] must be an object")
        platform_id = platform.get("id")
        _require(isinstance(platform_id, str) and platform_id, "platform id required")
        _require(platform_id not in by_id, f"duplicate UI platform {platform_id}")
        targets = platform.get("targets")
        _require(isinstance(targets, list) and targets, f"{platform_id}: targets required")
        _require(all(isinstance(item, str) and item for item in targets), f"{platform_id}: invalid target")
        _require(set(targets) == PLATFORM_TARGETS.get(platform_id), f"{platform_id}: invalid target set")
        for policy in REQUIRED_DEPENDENCY_POLICIES:
            _require(policy in platform, f"{platform_id}: dependency policy {policy} is required")
            _require(
                isinstance(platform[policy], list)
                and all(isinstance(item, str) and item for item in platform[policy]),
                f"{platform_id}: dependency policy {policy} must be a string array",
            )
        for policy, required_tokens in REQUIRED_POLICY_TOKENS.get(platform_id, {}).items():
            actual_tokens = set(platform[policy])
            missing_tokens = sorted(required_tokens - actual_tokens)
            extra_tokens = sorted(actual_tokens - required_tokens)
            _require(
                not missing_tokens and not extra_tokens,
                f"{platform_id}: dependency policy {policy} must match canonical tokens; "
                f"missing required tokens={missing_tokens}, unexpected tokens={extra_tokens}",
            )
        roots = platform.get("roots")
        _require(isinstance(roots, list) and roots, f"{platform_id}: roots required")
        resolved_roots = [
            _resolve_inside(root, item, f"{platform_id}.roots[{root_index}]")
            for root_index, item in enumerate(roots)
        ]
        for resolved in resolved_roots:
            _require(resolved.exists(), f"{platform_id}: missing UI root {resolved.relative_to(root)}")
        has_swift = any(
            path for resolved in resolved_roots for path in _iter_files(resolved, {".swift"})
        )
        has_rust = any(
            path for resolved in resolved_roots for path in _iter_files(resolved, {".rs"})
        )
        if has_swift:
            _require(platform["forbidden_swift_imports"], f"{platform_id}: Swift import policy is empty")
        if has_rust:
            _require(platform["forbidden_rust_modules"], f"{platform_id}: Rust module policy is empty")
            _require(platform["forbidden_cargo_dependencies"], f"{platform_id}: Cargo dependency policy is empty")
        platform["_resolved_roots"] = resolved_roots
        by_id[platform_id] = platform
    _require(set(by_id) == set(PLATFORM_TARGETS), "ui-map must declare shared-swiftui and windows-gpui")
    return by_id


def validate_platform_dependencies(
    root: Path, platforms: dict[str, dict[str, Any]]
) -> None:
    for platform_id, platform in platforms.items():
        roots = platform["_resolved_roots"]
        forbidden_imports = set(platform["forbidden_swift_imports"])
        import_pattern = re.compile(r"^\s*import\s+([A-Za-z_][A-Za-z0-9_]*)", re.MULTILINE)
        for ui_root in roots:
            for path in _iter_files(ui_root, {".swift"}):
                source = path.read_text(encoding="utf-8")
                for module in import_pattern.findall(source):
                    _require(
                        module not in forbidden_imports,
                        f"{platform_id}: {path.relative_to(root)} directly imports forbidden module {module}",
                    )
                for pattern in platform.get("forbidden_swift_source_patterns", []):
                    _require(
                        pattern not in source,
                        f"{platform_id}: {path.relative_to(root)} contains forbidden source pattern {pattern!r}",
                    )

        forbidden_modules = set(platform["forbidden_rust_modules"])
        use_pattern = re.compile(
            r"\b(?:use|extern\s+crate)\s+::?\s*([A-Za-z_][A-Za-z0-9_]*)"
        )
        for ui_root in roots:
            for path in _iter_files(ui_root, {".rs"}):
                source = path.read_text(encoding="utf-8")
                for module in use_pattern.findall(source):
                    _require(
                        module not in forbidden_modules,
                        f"{platform_id}: {path.relative_to(root)} directly uses forbidden module {module}",
                    )
                for pattern in platform.get("forbidden_rust_source_patterns", []):
                    _require(
                        pattern not in source,
                        f"{platform_id}: {path.relative_to(root)} contains forbidden source pattern {pattern!r}",
                    )

        forbidden_dependencies = set(platform["forbidden_cargo_dependencies"])
        for ui_root in roots:
            for manifest in ui_root.rglob("Cargo.toml"):
                dependencies = _cargo_dependency_names(manifest)
                blocked = sorted(dependencies & forbidden_dependencies)
                _require(
                    not blocked,
                    f"{platform_id}: {manifest.relative_to(root)} has forbidden dependencies {blocked}",
                )


def validate_adapter_semantics(mapping_id: str, adapter_evidence: list[dict[str, Any]]) -> None:
    required_markers = ADAPTER_BRANCH_MARKERS.get(mapping_id, set())
    present_markers = {
        evidence.get("marker")
        for evidence in adapter_evidence
        if isinstance(evidence, dict)
    }
    missing = sorted(required_markers - present_markers)
    _require(
        not missing,
        f"{mapping_id}: adapter evidence is missing required branch markers {missing}",
    )


def validate_write_adapter_sources(
    capability: dict[str, Any],
    adapter_evidence: list[dict[str, Any]],
) -> None:
    present_sources = {
        evidence.get("source")
        for evidence in adapter_evidence
        if isinstance(evidence, dict)
    }
    capability_id = str(capability.get("id", ""))
    if capability_id.startswith("workflow."):
        required_sources = WORKFLOW_WRITE_ADAPTER_REQUIRED_SOURCES
        if capability_id == "workflow.binding.commit":
            required_sources = (required_sources - {"Sources/KshiftCore/Workflow/RustWorkflowCockpit.swift"}) | {
                "Sources/KshiftCore/Workflow/RustWorkflowRepositoryBinding.swift"
            }
        if capability_id.startswith("workflow.transition.s3."):
            required_sources = (required_sources - {"Sources/KshiftCore/Workflow/RustWorkflowCockpit.swift"}) | {
                "Sources/KshiftCore/Workflow/RustWorkflowS3Handoff.swift"
            }
        _require((capability.get("confirmation") or {}).get("ui") == "required",
                 f"{capability_id}: workflow write UI requires explicit confirmation")
        symbol = ((capability.get("bindings") or {}).get("ffi_symbol") or {}).get("symbol")
        for source in ("Sources/KshiftFFI/KshiftRustClient.swift", "crates/kshift-ffi/src/workflow.rs"):
            _require(bool(symbol) and any(e.get("source") == source and e.get("marker") == symbol
                     for e in adapter_evidence if isinstance(e, dict)), f"{capability_id}: missing workflow FFI symbol in {source}")
    elif capability_id.startswith("github."):
        required_sources = GITHUB_WRITE_ADAPTER_REQUIRED_SOURCES
    else:
        required_sources = WRITE_ADAPTER_REQUIRED_SOURCES
    missing = sorted(required_sources - present_sources)
    _require(
        not missing,
        f"write capability mapping is missing adapter sources {missing}",
    )


def validate_ffi_command_marker(
    capability: dict[str, Any], adapter_evidence: list[dict[str, Any]]
) -> None:
    variant = (capability.get("bindings") or {}).get("command_variant")
    if variant not in FFI_COMMAND_VARIANTS:
        return
    ffi_markers = [
        evidence.get("marker")
        for evidence in adapter_evidence
        if isinstance(evidence, dict)
        and evidence.get("source") == "crates/kshift-ffi/src/command.rs"
    ]
    _require(
        any(isinstance(marker, str) and variant in marker for marker in ffi_markers),
        f"{capability.get('id')}: FFI adapter evidence must contain command token {variant}",
    )


def validate_mappings(
    root: Path,
    catalog: dict[str, Any],
    ui_map: dict[str, Any],
    platforms: dict[str, dict[str, Any]],
) -> None:
    capabilities = catalog.get("capabilities")
    _require(isinstance(capabilities, list) and capabilities, "catalog.capabilities required")
    by_id = {
        capability.get("id"): capability
        for capability in capabilities
        if isinstance(capability, dict)
    }
    ui_active = {
        capability_id
        for capability_id, capability in by_id.items()
        if isinstance(capability.get("exposure"), dict)
        and capability["exposure"].get("ui") in ACTIVE_UI_STATES
    }

    mappings = ui_map.get("mappings")
    _require(isinstance(mappings, list) and mappings, "ui-map.mappings must be non-empty")
    mapping_ids: set[str] = set()
    mapped_capabilities: set[str] = set()
    mapped_platforms: set[str] = set()
    mapping_sources: set[tuple[str, str, str]] = set()
    for index, mapping in enumerate(mappings):
        _require(isinstance(mapping, dict), f"ui-map.mappings[{index}] must be an object")
        mapping_id = mapping.get("id")
        _require(isinstance(mapping_id, str) and mapping_id, "UI mapping id required")
        _require(mapping_id not in mapping_ids, f"duplicate UI mapping {mapping_id}")
        mapping_ids.add(mapping_id)

        platform_id = mapping.get("platform")
        _require(platform_id in platforms, f"{mapping_id}: unknown platform {platform_id}")
        platform = platforms[platform_id]

        capability_id = mapping.get("capability")
        _require(capability_id in by_id, f"{mapping_id}: unregistered capability {capability_id}")
        capability = by_id[capability_id]
        _require(
            capability_id in ui_active,
            f"{mapping_id}: capability {capability_id} is not UI active/derived",
        )
        mapped_capabilities.add(capability_id)
        mapped_platforms.add(platform_id)

        for field in ("surface",):
            _require(isinstance(mapping.get(field), str) and mapping[field], f"{mapping_id}: {field} required")
        markers = mapping.get("markers")
        _require(isinstance(markers, list) and markers, f"{mapping_id}: markers required")
        _require(all(isinstance(marker, str) and marker for marker in markers), f"{mapping_id}: invalid marker")

        source = _resolve_inside(root, mapping.get("source"), f"{mapping_id}.source")
        _require(source.exists() and source.is_file(), f"{mapping_id}: source does not exist")
        _require(
            _is_under(source, platform["_resolved_roots"]),
            f"{mapping_id}: source is outside {platform_id} roots",
        )
        if platform_id == "windows-gpui":
            _require(
                "crates/kshift-windows-gpui/" in source.as_posix(),
                f"{mapping_id}: Windows mappings must point to a gpui call site",
            )
        source_text = source.read_text(encoding="utf-8")
        missing = [marker for marker in markers if marker not in source_text]
        _require(not missing, f"{mapping_id}: source markers not found: {missing}")
        adapter_evidence = mapping.get("adapter_evidence", [])
        _require(isinstance(adapter_evidence, list), f"{mapping_id}: adapter_evidence must be an array")
        if capability.get("effect") in {"write", "destructive"}:
            _require(
                bool(adapter_evidence),
                f"{mapping_id}: write capability mapping needs adapter_evidence",
            )
            validate_write_adapter_sources(capability, adapter_evidence)
            validate_ffi_command_marker(capability, adapter_evidence)
        for index, evidence in enumerate(adapter_evidence):
            _require(isinstance(evidence, dict), f"{mapping_id}: adapter_evidence[{index}] must be an object")
            evidence_source = _resolve_inside(
                root,
                evidence.get("source"),
                f"{mapping_id}.adapter_evidence[{index}].source",
            )
            _require(
                evidence_source.exists() and evidence_source.is_file(),
                f"{mapping_id}: adapter evidence source does not exist",
            )
            marker = evidence.get("marker")
            _require(isinstance(marker, str) and marker, f"{mapping_id}: adapter evidence marker required")
            _require(
                marker in evidence_source.read_text(encoding="utf-8"),
                f"{mapping_id}: adapter evidence marker not found: {marker}",
            )
        validate_adapter_semantics(mapping_id, adapter_evidence)
        mapping_sources.add((platform_id, mapping["source"], capability_id))

    missing_mappings = sorted(ui_active - mapped_capabilities)
    _require(not missing_mappings, f"UI-active capabilities need mappings: {missing_mappings}")
    extra_mappings = sorted(mapped_capabilities - ui_active)
    _require(not extra_mappings, f"UI mappings require active UI exposure: {extra_mappings}")
    for platform_id, platform in platforms.items():
        for target in platform["targets"]:
            _require(
                platform_id in mapped_platforms,
                f"{target}: platform {platform_id} needs at least one mapping",
            )

    swift_platform = platforms["shared-swiftui"]
    for ui_root in swift_platform["_resolved_roots"]:
        for path in _iter_files(ui_root, {".swift"}):
            source = path.read_text(encoding="utf-8")
            if "TaskCommand" not in source and "CommandEnvelope" not in source:
                continue
            relative_source = path.relative_to(root).as_posix()
            for capability_id, patterns in SWIFT_COMMAND_PATTERNS.items():
                if not any(pattern.search(source) for pattern in patterns):
                    continue
                _require(
                    ("shared-swiftui", relative_source, capability_id) in mapping_sources,
                    "unmapped SwiftUI command: "
                    f"{relative_source} references {capability_id}",
                )


def validate_exceptions(
    root: Path,
    ui_exceptions: dict[str, Any],
    platforms: dict[str, dict[str, Any]],
    today: dt.date,
) -> None:
    _require(ui_exceptions.get("schema_version") == 1, "ui-exceptions.schema_version must be 1")
    updated = _parse_date(ui_exceptions.get("updated"), "ui-exceptions.updated")
    _require(updated <= today, "ui-exceptions.updated cannot be in the future")
    items = ui_exceptions.get("items")
    _require(isinstance(items, list), "ui-exceptions.items must be an array")
    ids: set[str] = set()
    for index, item in enumerate(items):
        _require(isinstance(item, dict), f"ui-exceptions.items[{index}] must be an object")
        exception_id = item.get("id")
        _require(isinstance(exception_id, str) and exception_id, "UI exception id required")
        _require(exception_id not in ids, f"duplicate UI exception {exception_id}")
        ids.add(exception_id)

        platform_id = item.get("platform")
        _require(platform_id in platforms, f"{exception_id}: unknown platform {platform_id}")
        platform = platforms[platform_id]
        surface = _resolve_inside(root, item.get("surface"), f"{exception_id}.surface")
        _require(surface.exists() and surface.is_file(), f"{exception_id}: surface does not exist")
        _require(
            _is_under(surface, platform["_resolved_roots"]),
            f"{exception_id}: surface is outside {platform_id} roots",
        )
        surface_text = surface.read_text(encoding="utf-8")
        forbidden_markers = [
            marker for marker in EXCEPTION_FORBIDDEN_MARKERS if marker in surface_text
        ]
        _require(
            not forbidden_markers,
            f"{exception_id}: UI-only exception contains network/persistence/business markers "
            f"{forbidden_markers}",
        )

        reason = item.get("reason")
        _require(isinstance(reason, str) and len(reason) >= 20, f"{exception_id}: reason required")
        owner = item.get("owner")
        _require(isinstance(owner, str) and owner.startswith("@"), f"{exception_id}: owner required")
        verification = item.get("verification")
        _require(
            isinstance(verification, str) and verification,
            f"{exception_id}: verification required",
        )
        _require(
            item.get("kind") in EXCEPTION_KINDS,
            f"{exception_id}: invalid UI-only exception kind",
        )
        _require(
            item.get("contains_business_state") is False,
            f"{exception_id}: UI-only exceptions must not contain business state",
        )
        review_by = _parse_date(item.get("review_by"), f"{exception_id}.review_by")
        _require(review_by >= today, f"{exception_id}: review_by is expired")
        _require(
            0 <= (review_by - updated).days <= 180,
            f"{exception_id}: review_by must be within 180 days of updated",
        )


def validate_repository(
    root: Path = ROOT,
    *,
    catalog_path: Path = CATALOG_PATH,
    ui_map_path: Path = UI_MAP_PATH,
    ui_exceptions_path: Path = UI_EXCEPTIONS_PATH,
    today: dt.date | None = None,
) -> tuple[int, int, int]:
    root = root.resolve()
    today = today or dt.date.today()
    catalog = _load_json(root / catalog_path)
    ui_map = _load_json(root / ui_map_path)
    ui_exceptions = _load_json(root / ui_exceptions_path)
    _require(ui_map.get("schema_version") == 1, "ui-map.schema_version must be 1")
    _parse_date(ui_map.get("updated"), "ui-map.updated")
    platforms = validate_platforms(root, ui_map)
    validate_platform_dependencies(root, platforms)
    validate_mappings(root, catalog, ui_map, platforms)
    validate_exceptions(root, ui_exceptions, platforms, today)
    return len(platforms), len(ui_map["mappings"]), len(ui_exceptions["items"])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--catalog", type=Path, default=CATALOG_PATH)
    parser.add_argument("--ui-map", type=Path, default=UI_MAP_PATH)
    parser.add_argument("--ui-exceptions", type=Path, default=UI_EXCEPTIONS_PATH)
    parser.add_argument("--today", type=dt.date.fromisoformat)
    args = parser.parse_args(argv)
    try:
        platform_count, mapping_count, exception_count = validate_repository(
            args.root,
            catalog_path=args.catalog,
            ui_map_path=args.ui_map,
            ui_exceptions_path=args.ui_exceptions,
            today=args.today,
        )
    except (ValidationError, OSError) as error:
        print(f"UI capability boundary check failed: {error}", file=sys.stderr)
        return 1
    print(
        "UI capability boundary check passed: "
        f"{platform_count} platforms, {mapping_count} mappings, {exception_count} exceptions."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
