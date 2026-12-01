#!/usr/bin/env python3
"""Validate the canonical capability catalog and its implementation bindings."""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any, Iterable

ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = ROOT / "capabilities" / "catalog.v1.json"
PROTO_ROOT = ROOT / "proto"
CORE_API_PATH = ROOT / "crates" / "kshift-server" / "src" / "core_api.rs"
FFI_ROOT = ROOT / "crates" / "kshift-ffi" / "src"
MIGRATION_PATH = ROOT / "capabilities" / "migration.v1.json"
UI_EXCEPTIONS_PATH = ROOT / "capabilities" / "ui-exceptions.v1.json"

CAPABILITY_ID_RE = re.compile(r"^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)+$")
EXPOSURE_STATES = {"active", "derived", "planned", "forbidden", "not_applicable"}
SURFACES = ("grpc", "core", "client", "ffi", "cli", "mcp", "ui")
WRITE_EFFECTS = {"write", "destructive"}


class ValidationError(ValueError):
    """Raised when the capability catalog is inconsistent."""


def load_catalog(path: Path = CATALOG_PATH) -> dict[str, Any]:
    try:
        return json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as error:
        raise ValidationError(f"cannot read catalog {path}: {error}") from error


def _descriptor_objects(root: dict[str, Any], key: str) -> Iterable[dict[str, Any]]:
    for file in root.get("file", []):
        for item in file.get(key, []) or []:
            yield item


def proto_bindings(proto_root: Path = PROTO_ROOT) -> tuple[set[str], set[str]]:
    command = (
        ["buf", "build", "--as-file-descriptor-set", "-o", "-#format=json"]
        if shutil.which("buf")
        else [
            "npx",
            "--yes",
            "@bufbuild/buf",
            "build",
            "--as-file-descriptor-set",
            "-o",
            "-#format=json",
        ]
    )
    result = subprocess.run(
        command,
        cwd=proto_root.parent,
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise ValidationError(f"buf descriptor build failed: {result.stderr.strip()}")
    try:
        descriptor = json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise ValidationError(f"buf descriptor output is not JSON: {error}") from error

    rpc_names = {
        method["name"]
        for service in _descriptor_objects(descriptor, "service")
        for method in service.get("method", []) or []
    }
    command_variants: set[str] = set()
    for message in _descriptor_objects(descriptor, "messageType"):
        if message.get("name") not in {"CommandEnvelope", "PlanCommand"}:
            continue
        for field in message.get("field", []) or []:
            type_name = str(field.get("typeName", ""))
            if type_name.startswith(".kshift.v1."):
                command_variants.add(str(field["name"]))
    return rpc_names, command_variants


def core_api_methods(path: Path = CORE_API_PATH) -> set[str]:
    source = path.read_text()
    marker = "pub trait CoreApi:"
    start = source.find(marker)
    if start < 0:
        raise ValidationError("CoreApi trait not found")
    end = source.find("\n}", start)
    if end < 0:
        raise ValidationError("CoreApi trait body is unterminated")
    return set(re.findall(r"\basync\s+fn\s+(\w+)\s*\(", source[start:end]))


def ffi_symbols(root: Path = FFI_ROOT) -> set[str]:
    symbols: set[str] = set()
    for path in root.glob("*.rs"):
        source = path.read_text()
        symbols.update(
            re.findall(r'extern\s+"C"\s+fn\s+(\w+)\s*\(', source)
        )
    return symbols


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise ValidationError(message)


def validate_auxiliary_files(
    catalog: dict[str, Any],
    migration: dict[str, Any],
    ui_exceptions: dict[str, Any],
) -> None:
    capability_ids = {item["id"] for item in catalog["capabilities"]}
    _require(migration.get("schema_version") == 1, "migration schema_version must be 1")
    _require(migration.get("owner") == "@wyz541", "migration owner must be @wyz541")
    entries = migration.get("items")
    _require(isinstance(entries, list) and entries, "migration items must be non-empty")
    migration_ids = [entry.get("capability") for entry in entries]
    _require(len(migration_ids) == len(set(migration_ids)), "migration capability ids must be unique")
    _require(set(migration_ids) == capability_ids, "migration must cover every catalog capability")
    for entry in entries:
        _require(bool(entry.get("next_step")), f"{entry['capability']}: next_step required")
        _require(bool(entry.get("owner")), f"{entry['capability']}: migration owner required")
        _require(
            bool(re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(entry.get("review_by", "")))),
            f"{entry['capability']}: migration review_by must be YYYY-MM-DD",
        )

    _require(ui_exceptions.get("schema_version") == 1, "UI exceptions schema_version must be 1")
    exceptions = ui_exceptions.get("items")
    _require(isinstance(exceptions, list), "UI exceptions items must be an array")
    exception_ids: set[str] = set()
    for exception in exceptions:
        exception_id = exception.get("id")
        _require(isinstance(exception_id, str) and exception_id, "UI exception id required")
        _require(exception_id not in exception_ids, f"duplicate UI exception {exception_id}")
        exception_ids.add(exception_id)
        _require(exception.get("contains_business_state") is False, f"{exception_id}: must not contain business state")
        _require(bool(exception.get("owner")), f"{exception_id}: owner required")
        _require(bool(exception.get("verification")), f"{exception_id}: verification required")
        _require(
            bool(re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(exception.get("review_by", "")))),
            f"{exception_id}: review_by must be YYYY-MM-DD",
        )


def _binding_method(binding: Any) -> str | None:
    if isinstance(binding, dict):
        method = binding.get("method")
        return method if isinstance(method, str) else None
    return None


def validate_catalog(
    catalog: dict[str, Any],
    *,
    rpc_names: set[str] | None = None,
    command_variants: set[str] | None = None,
    core_methods: set[str] | None = None,
    ffi_names: set[str] | None = None,
) -> None:
    _require(catalog.get("schema_version") == 1, "schema_version must be 1")
    _require(catalog.get("catalog_version") == 1, "catalog_version must be 1")
    capabilities = catalog.get("capabilities")
    _require(isinstance(capabilities, list) and capabilities, "capabilities must be non-empty")

    ids = [capability.get("id") for capability in capabilities]
    _require(all(isinstance(value, str) for value in ids), "every capability needs a string id")
    _require(len(ids) == len(set(ids)), "capability ids must be unique")
    _require(ids == sorted(ids), "capabilities must be sorted by id")

    mcp_tools: set[str] = set()
    for capability in capabilities:
        cap_id = capability["id"]
        _require(bool(CAPABILITY_ID_RE.fullmatch(cap_id)), f"{cap_id}: invalid id")
        _require(capability.get("since") == 1, f"{cap_id}: since must be 1")
        _require(bool(capability.get("summary")), f"{cap_id}: summary is required")
        status = capability.get("status")
        _require(status in {"active", "deprecated", "known_gap"}, f"{cap_id}: invalid status")
        effect = capability.get("effect")
        _require(effect in {"read", "write", "destructive"}, f"{cap_id}: invalid effect")
        _require(isinstance(capability.get("errors"), list), f"{cap_id}: errors must be an array")
        _require(
            isinstance(capability.get("input_schema"), dict),
            f"{cap_id}: input_schema must be an object",
        )
        _require(
            isinstance(capability.get("output_schema"), dict),
            f"{cap_id}: output_schema must be an object",
        )
        _require(isinstance(capability.get("revision"), dict), f"{cap_id}: revision required")
        _require(isinstance(capability.get("recovery"), dict), f"{cap_id}: recovery required")

        exposure = capability.get("exposure")
        _require(isinstance(exposure, dict), f"{cap_id}: exposure required")
        _require(set(exposure) == set(SURFACES), f"{cap_id}: exposure surfaces mismatch")
        for surface, state in exposure.items():
            _require(state in EXPOSURE_STATES, f"{cap_id}: invalid {surface} exposure")

        bindings = capability.get("bindings")
        _require(isinstance(bindings, dict), f"{cap_id}: bindings required")
        _require(
            set(bindings)
            == {
                "grpc",
                "command_variant",
                "core_api",
                "client",
                "ffi_symbol",
                "mcp_tool",
                "cli_dispatch",
            },
            f"{cap_id}: binding fields mismatch",
        )

        known_gap = capability.get("known_gap")
        if status == "known_gap":
            _require(isinstance(known_gap, dict), f"{cap_id}: known_gap metadata required")
            _require(bool(known_gap.get("owner")), f"{cap_id}: known_gap owner required")
            _require(bool(known_gap.get("reason")), f"{cap_id}: known_gap reason required")
            _require(
                bool(re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(known_gap.get("review_by", "")))),
                f"{cap_id}: known_gap review_by must be YYYY-MM-DD",
            )
            _require(
                exposure["core"] == "forbidden",
                f"{cap_id}: known-gap capability must not expose Core API",
            )
        else:
            _require(known_gap is None, f"{cap_id}: non-known-gap cannot set known_gap")

        if effect in WRITE_EFFECTS:
            idempotency = capability.get("idempotency")
            _require(isinstance(idempotency, dict), f"{cap_id}: write capability needs idempotency")
            _require(
                isinstance(capability.get("confirmation"), dict),
                f"{cap_id}: write capability needs confirmation metadata",
            )
            _require(
                exposure["mcp"] != "active",
                f"{cap_id}: MCP must remain read-only for write capabilities",
            )

        grpc_binding = bindings.get("grpc")
        if rpc_names is not None and isinstance(grpc_binding, dict) and grpc_binding.get("rpc"):
            _require(
                grpc_binding["rpc"] in rpc_names,
                f"{cap_id}: unknown gRPC RPC {grpc_binding['rpc']}",
            )
        variant = bindings.get("command_variant")
        if command_variants is not None and variant is not None:
            _require(variant in command_variants, f"{cap_id}: unknown command variant {variant}")

        core_method = _binding_method(bindings.get("core_api"))
        if core_methods is not None and core_method is not None:
            _require(
                core_method in core_methods,
                f"{cap_id}: unknown Core API method {core_method}",
            )

        ffi_binding = bindings.get("ffi_symbol")
        if ffi_names is not None and isinstance(ffi_binding, dict) and ffi_binding.get("symbol"):
            _require(
                ffi_binding["symbol"] in ffi_names,
                f"{cap_id}: unknown FFI symbol {ffi_binding['symbol']}",
            )

        if exposure["mcp"] == "active":
            tool = bindings.get("mcp_tool")
            _require(isinstance(tool, str) and tool, f"{cap_id}: active MCP binding needs tool")
            _require(tool not in mcp_tools, f"{cap_id}: duplicate MCP tool {tool}")
            mcp_tools.add(tool)
        else:
            _require(
                bindings.get("mcp_tool") is None,
                f"{cap_id}: non-active MCP exposure must not declare a tool",
            )

        if exposure["cli"] == "active":
            _require(
                isinstance(bindings.get("cli_dispatch"), str),
                f"{cap_id}: active CLI binding needs dispatch",
            )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, default=CATALOG_PATH)
    args = parser.parse_args(argv)
    try:
        catalog = load_catalog(args.catalog)
        rpc_names, command_variants = proto_bindings()
        validate_catalog(
            catalog,
            rpc_names=rpc_names,
            command_variants=command_variants,
            core_methods=core_api_methods(),
            ffi_names=ffi_symbols(),
        )
        validate_auxiliary_files(
            catalog,
            json.loads(MIGRATION_PATH.read_text()),
            json.loads(UI_EXCEPTIONS_PATH.read_text()),
        )
    except ValidationError as error:
        print(f"Capability catalog check failed: {error}", file=sys.stderr)
        return 1
    print(
        "Capability catalog check passed: "
        f"{len(catalog['capabilities'])} capabilities, {len(rpc_names)} RPCs."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
