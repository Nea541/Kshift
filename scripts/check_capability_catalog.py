#!/usr/bin/env python3
"""Validate the canonical capability catalog and its implementation bindings."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any, Iterable

ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = ROOT / "capabilities" / "catalog.v1.json"
MIGRATION_PATH = ROOT / "capabilities" / "migration.v1.json"
UI_EXCEPTIONS_PATH = ROOT / "capabilities" / "ui-exceptions.v1.json"
FIXTURE_MANIFEST_PATH = ROOT / "capabilities" / "fixtures" / "manifest.v1.json"
PROTO_ROOT = ROOT / "proto"
CORE_API_PATHS = (
    ROOT / "crates" / "kshift-server" / "src" / "core_api.rs",
    ROOT / "crates" / "kshift-server" / "src" / "core_watch_api.rs",
    ROOT / "crates" / "kshift-server" / "src" / "core_github_api.rs",
    ROOT / "crates" / "kshift-server" / "src" / "core_attachment_api.rs",
    ROOT / "crates" / "kshift-server" / "src" / "core_pipeline_api.rs",
    ROOT / "crates" / "kshift-server" / "src" / "workflow.rs",
    ROOT / "crates" / "kshift-server" / "src" / "workflow" / "pipeline.rs",
    ROOT / "crates" / "kshift-server" / "src" / "workflow" / "repo_binding.rs",
    ROOT / "crates" / "kshift-server" / "src" / "workflow" / "s3.rs",
    ROOT / "crates" / "kshift-server" / "src" / "workflow" / "automation.rs",
)
FFI_ROOT = ROOT / "crates" / "kshift-ffi" / "src"
FFI_HEADER = ROOT / "include" / "kshift_ffi.h"
MCP_PROTOCOL_PATH = ROOT / "crates" / "kshift-mcp" / "src" / "protocol.rs"
CLI_DISPATCH_PATH = ROOT / "crates" / "kshift-cli" / "src" / "dispatch.rs"

CAPABILITY_ID_RE = re.compile(r"^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)+$")
EXPOSURE_STATES = {"active", "derived", "planned", "forbidden", "not_applicable"}
SURFACES = ("grpc", "core", "client", "ffi", "cli", "mcp", "ui")
ACTIVE_SURFACES = {"active", "derived"}
WRITE_EFFECTS = {"write", "destructive"}
MIGRATION_STATES = {"active", "planned", "known_gap"}
JSON_TYPES = {"null", "boolean", "object", "array", "number", "string", "integer"}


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


def _short_type_name(value: str) -> str:
    return value.rsplit(".", 1)[-1]


def proto_bindings(
    proto_root: Path = PROTO_ROOT,
) -> tuple[set[str], dict[str, set[str]]]:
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

    messages = {
        message["name"]: message
        for message in _descriptor_objects(descriptor, "messageType")
    }
    rpc_names: set[str] = set()
    rpc_variants: dict[str, set[str]] = {}
    for service in _descriptor_objects(descriptor, "service"):
        for method in service.get("method", []) or []:
            rpc_name = str(method["name"])
            rpc_names.add(rpc_name)
            request_type = _short_type_name(str(method.get("inputType", "")))
            request = messages.get(request_type, {})
            variants: set[str] = set()
            for field in request.get("field", []) or []:
                target = messages.get(_short_type_name(str(field.get("typeName", ""))))
                if not target or not target.get("oneofDecl"):
                    continue
                variants.update(
                    str(oneof_field["name"])
                    for oneof_field in target.get("field", []) or []
                    if "oneofIndex" in oneof_field
                    and not oneof_field.get("proto3Optional")
                    and oneof_field.get("typeName")
                )
            rpc_variants[rpc_name] = variants
    return rpc_names, rpc_variants


def core_api_methods(path: Path | None = None) -> set[str]:
    paths = (path,) if path is not None else CORE_API_PATHS
    methods: set[str] = set()
    for source_path in paths:
        source = source_path.read_text()
        methods.update(re.findall(r"\basync\s+fn\s+(\w+)\s*\(", source))
    _require(bool(methods), "no shell-neutral Core API methods found")
    return methods


def ffi_exports(root: Path = FFI_ROOT) -> set[str]:
    symbols: set[str] = set()
    pattern = re.compile(
        r'#\[no_mangle\]\s*pub(?:\s+unsafe)?\s+extern\s+"C"\s+fn\s+(\w+)\s*\('
    )
    for path in root.glob("*.rs"):
        symbols.update(pattern.findall(path.read_text()))
    return symbols


def ffi_header_symbols(path: Path = FFI_HEADER) -> set[str]:
    source = path.read_text()
    return set(re.findall(r"\b(kshift_[a-z0-9_]+)\s*\(", source))


def mcp_dispatch_tools(path: Path = MCP_PROTOCOL_PATH) -> set[str]:
    source = path.read_text()
    marker = "match name {"
    start = source.find(marker)
    if start < 0:
        raise ValidationError("MCP tool dispatch match not found")
    end = source.find("_ =>", start)
    if end < 0:
        raise ValidationError("MCP tool dispatch default arm not found")
    return set(
        re.findall(
            r'(?m)^\s*"([a-z][a-z0-9_]*)"\s*(?:=>|\|)',
            source[start:end],
        )
    )


def cli_dispatch_names(path: Path = CLI_DISPATCH_PATH) -> set[str]:
    source = path.read_text()
    marker = "match cli_dispatch {"
    start = source.find(marker)
    if start < 0:
        raise ValidationError("CLI capability dispatch match not found")
    end = source.find("_ =>", start)
    if end < 0:
        raise ValidationError("CLI capability dispatch default arm not found")
    return set(
        re.findall(
            r'(?m)^\s*"([a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)+)"\s*=>',
            source[start:end],
        )
    )


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise ValidationError(message)


def _binding_method(binding: Any) -> str | None:
    if isinstance(binding, dict):
        method = binding.get("method")
        return method if isinstance(method, str) else None
    return None


def _binding_symbol(binding: Any) -> str | None:
    if isinstance(binding, dict):
        symbol = binding.get("symbol")
        return symbol if isinstance(symbol, str) else None
    return None


def _parse_date(value: Any, field: str) -> dt.date:
    try:
        return dt.date.fromisoformat(str(value))
    except ValueError as error:
        raise ValidationError(f"{field} must be YYYY-MM-DD") from error


def _validate_schema_type(schema: Any, path: str) -> None:
    _require(isinstance(schema, dict), f"{path} must be an object")
    value = schema.get("type")
    if value is None:
        return
    types = value if isinstance(value, list) else [value]
    _require(bool(types), f"{path}.type must not be empty")
    for item in types:
        _require(item in JSON_TYPES, f"{path}.type has invalid value {item!r}")


def validate_catalog(
    catalog: dict[str, Any],
    *,
    rpc_names: set[str] | None = None,
    rpc_variants: dict[str, set[str]] | None = None,
    core_methods: set[str] | None = None,
    ffi_names: set[str] | None = None,
    ffi_header_names: set[str] | None = None,
    mcp_dispatch_names: set[str] | None = None,
    cli_dispatch_names: set[str] | None = None,
) -> None:
    _require(catalog.get("schema_version") == 1, "schema_version must be 1")
    _require(catalog.get("catalog_version") == 1, "catalog_version must be 1")
    catalog_updated = _parse_date(catalog.get("updated"), "catalog.updated")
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
        auth = capability.get("auth")
        _require(
            auth in {
                "authenticated",
                "project_viewer",
                "project_editor",
                "project_admin",
                "workspace_member",
                "workspace_owner_or_admin",
                "project_member_manager",
                "automation_workload",
                "apple_authentication",
            },
            f"{cap_id}: invalid auth",
        )
        _require(isinstance(capability.get("errors"), list), f"{cap_id}: errors must be an array")
        _validate_schema_type(capability.get("input_schema"), f"{cap_id}.input_schema")
        _validate_schema_type(capability.get("output_schema"), f"{cap_id}.output_schema")

        adapter_schemas = capability.get("adapter_schemas", {})
        _require(isinstance(adapter_schemas, dict), f"{cap_id}: adapter_schemas must be an object")
        _require(
            set(adapter_schemas) <= {"grpc", "ffi", "cli", "mcp"},
            f"{cap_id}: unsupported adapter schema surface",
        )
        for surface, schemas in adapter_schemas.items():
            _require(isinstance(schemas, dict) and schemas, f"{cap_id}.{surface}: schemas required")
            _require(
                set(schemas) <= {"input_schema", "output_schema"},
                f"{cap_id}.{surface}: invalid schema direction",
            )
            for direction, schema in schemas.items():
                _validate_schema_type(schema, f"{cap_id}.{surface}.{direction}")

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
            review_by = _parse_date(known_gap.get("review_by"), f"{cap_id}.known_gap.review_by")
            _require(
                (review_by - catalog_updated).days <= 180,
                f"{cap_id}: known_gap review_by exceeds 180 days",
            )
            _require(
                exposure["core"] == "forbidden",
                f"{cap_id}: known-gap capability must not expose Core API",
            )
        else:
            _require(known_gap is None, f"{cap_id}: non-known-gap cannot set known_gap")

        if effect in WRITE_EFFECTS:
            _require(
                isinstance(capability.get("idempotency"), dict),
                f"{cap_id}: write capability needs idempotency",
            )
            _require(
                isinstance(capability.get("confirmation"), dict),
                f"{cap_id}: write capability needs confirmation metadata",
            )
            _require(
                exposure["mcp"] != "active",
                f"{cap_id}: MCP must remain read-only for write capabilities",
            )
        confirmation = capability.get("confirmation")
        if confirmation is not None:
            _require(isinstance(confirmation, dict), f"{cap_id}: confirmation must be an object")
        confirmation = confirmation or {}
        if auth == "automation_workload":
            _require(
                confirmation.get("automation") == "policy_required",
                f"{cap_id}: automation workload needs policy confirmation metadata",
            )
            _require(
                confirmation.get("cli") == "not_applicable"
                and confirmation.get("ui") == "not_applicable",
                f"{cap_id}: automation workload cannot require interactive confirmation",
            )
            _require(
                exposure["mcp"] == "forbidden",
                f"{cap_id}: automation workload must not be exposed through MCP",
            )

        grpc_binding = bindings.get("grpc")
        grpc_rpc = grpc_binding.get("rpc") if isinstance(grpc_binding, dict) else None
        if exposure["grpc"] in ACTIVE_SURFACES:
            _require(grpc_rpc is not None, f"{cap_id}: active gRPC exposure needs an RPC")
        variant = bindings.get("command_variant")
        if rpc_names is not None and grpc_rpc is not None:
            _require(grpc_rpc in rpc_names, f"{cap_id}: unknown gRPC RPC {grpc_rpc}")
        if rpc_variants is not None and grpc_rpc in rpc_variants:
            allowed_variants = rpc_variants[grpc_rpc]
            if allowed_variants:
                _require(
                    variant in allowed_variants,
                    f"{cap_id}: {grpc_rpc} does not carry command variant {variant}",
                )
            else:
                _require(
                    variant is None,
                    f"{cap_id}: {grpc_rpc} does not carry command variants",
                )
        if variant is not None:
            _require(grpc_rpc is not None, f"{cap_id}: command variant needs gRPC RPC")

        core_binding = bindings.get("core_api")
        core_method = _binding_method(core_binding)
        if exposure["core"] in ACTIVE_SURFACES:
            _require(
                core_method is not None,
                f"{cap_id}: active Core exposure needs a method binding",
            )
        if core_methods is not None and core_method is not None:
            _require(core_method in core_methods, f"{cap_id}: unknown Core API method {core_method}")
        if isinstance(core_binding, dict) and core_binding.get("command") is not None:
            _require(
                core_binding["command"] == variant,
                f"{cap_id}: Core command binding must match command_variant",
            )

        client_binding = bindings.get("client")
        client_method = _binding_method(client_binding)
        if exposure["client"] in ACTIVE_SURFACES:
            _require(
                client_method is not None,
                f"{cap_id}: active client exposure needs a method binding",
            )

        ffi_symbol = _binding_symbol(bindings.get("ffi_symbol"))
        if exposure["ffi"] in ACTIVE_SURFACES:
            _require(ffi_symbol is not None, f"{cap_id}: active FFI exposure needs a symbol")
        if ffi_symbol is not None:
            if ffi_names is not None:
                _require(ffi_symbol in ffi_names, f"{cap_id}: unknown FFI export {ffi_symbol}")
            if ffi_header_names is not None:
                _require(
                    ffi_symbol in ffi_header_names,
                    f"{cap_id}: FFI symbol is absent from the C header: {ffi_symbol}",
                )

        if exposure["mcp"] == "active":
            tool = bindings.get("mcp_tool")
            _require(isinstance(tool, str) and tool, f"{cap_id}: active MCP binding needs tool")
            _require(tool not in mcp_tools, f"{cap_id}: duplicate MCP tool {tool}")
            if mcp_dispatch_names is not None:
                _require(
                    tool in mcp_dispatch_names,
                    f"{cap_id}: MCP tool has no dispatch arm: {tool}",
                )
            mcp_tools.add(tool)
        else:
            _require(
                bindings.get("mcp_tool") is None,
                f"{cap_id}: non-active MCP exposure must not declare a tool",
            )

        if exposure["cli"] in ACTIVE_SURFACES:
            cli_dispatch = bindings.get("cli_dispatch")
            _require(
                isinstance(cli_dispatch, str),
                f"{cap_id}: active CLI binding needs dispatch",
            )
            if cli_dispatch_names is not None:
                _require(
                    cli_dispatch in cli_dispatch_names,
                    f"{cap_id}: CLI capability has no typed dispatch: {cli_dispatch}",
                )
            _require(
                cli_dispatch == cap_id,
                f"{cap_id}: CLI dispatch must equal capability id, got {cli_dispatch!r}",
            )


def validate_auxiliary_files(
    catalog: dict[str, Any],
    migration: dict[str, Any],
    ui_exceptions: dict[str, Any],
) -> None:
    capability_ids = {item["id"] for item in catalog["capabilities"]}
    by_id = {item["id"]: item for item in catalog["capabilities"]}
    _require(migration.get("schema_version") == 1, "migration schema_version must be 1")
    _require(migration.get("owner") == "@wyz541", "migration owner must be @wyz541")
    migration_updated = _parse_date(migration.get("updated"), "migration.updated")
    entries = migration.get("items")
    _require(isinstance(entries, list) and entries, "migration items must be non-empty")
    migration_ids = [entry.get("capability") for entry in entries]
    _require(len(migration_ids) == len(set(migration_ids)), "migration capability ids must be unique")
    _require(set(migration_ids) == capability_ids, "migration must cover every catalog capability")
    for entry in entries:
        cap_id = entry["capability"]
        _require(entry.get("state") in MIGRATION_STATES, f"{cap_id}: invalid migration state")
        _require(
            entry["state"] == by_id[cap_id]["status"],
            f"{cap_id}: migration state must match catalog status",
        )
        _require(bool(entry.get("next_step")), f"{cap_id}: next_step required")
        _require(bool(entry.get("owner")), f"{cap_id}: migration owner required")
        review_by = _parse_date(entry.get("review_by"), f"{cap_id}.review_by")
        _require(
            (review_by - migration_updated).days <= 180,
            f"{cap_id}: migration review_by exceeds 180 days",
        )

    _require(ui_exceptions.get("schema_version") == 1, "UI exceptions schema_version must be 1")
    exceptions_updated = _parse_date(ui_exceptions.get("updated"), "ui_exceptions.updated")
    exceptions = ui_exceptions.get("items")
    _require(isinstance(exceptions, list), "UI exceptions items must be an array")
    exception_ids: set[str] = set()
    for exception in exceptions:
        exception_id = exception.get("id")
        _require(isinstance(exception_id, str) and exception_id, "UI exception id required")
        _require(exception_id not in exception_ids, f"duplicate UI exception {exception_id}")
        exception_ids.add(exception_id)
        for field in ("platform", "surface", "kind", "reason", "owner", "verification"):
            _require(bool(exception.get(field)), f"{exception_id}: {field} required")
        _require(
            exception.get("contains_business_state") is False,
            f"{exception_id}: must not contain business state",
        )
        review_by = _parse_date(exception.get("review_by"), f"{exception_id}.review_by")
        _require(
            (review_by - exceptions_updated).days <= 180,
            f"{exception_id}: review_by exceeds 180 days",
        )


def _matches_type(instance: Any, expected: str) -> bool:
    if expected == "null":
        return instance is None
    if expected == "object":
        return isinstance(instance, dict)
    if expected == "array":
        return isinstance(instance, list)
    if expected == "string":
        return isinstance(instance, str)
    if expected == "boolean":
        return isinstance(instance, bool)
    if expected == "integer":
        return isinstance(instance, int) and not isinstance(instance, bool)
    if expected == "number":
        return isinstance(instance, (int, float)) and not isinstance(instance, bool)
    return False


def validate_instance(schema: dict[str, Any], instance: Any, path: str = "$") -> None:
    if "allOf" in schema:
        for branch in schema["allOf"]:
            validate_instance(branch, instance, path)
    if "anyOf" in schema:
        failures: list[str] = []
        for index, branch in enumerate(schema["anyOf"]):
            try:
                validate_instance(branch, instance, path)
                break
            except ValidationError as error:
                failures.append(f"[{index}] {error}")
        else:
            raise ValidationError(f"{path}: failed every anyOf branch; {failures}")
    if "oneOf" in schema:
        failures: list[str] = []
        matches = 0
        for index, branch in enumerate(schema["oneOf"]):
            try:
                validate_instance(branch, instance, path)
                matches += 1
            except ValidationError as error:
                failures.append(f"[{index}] {error}")
        _require(matches == 1, f"{path}: must match exactly one oneOf branch; {failures}")

    expected = schema.get("type")
    if expected is not None:
        types = expected if isinstance(expected, list) else [expected]
        _require(
            any(_matches_type(instance, item) for item in types),
            f"{path}: expected type {types}, got {type(instance).__name__}",
        )
    if "const" in schema:
        _require(instance == schema["const"], f"{path}: expected const {schema['const']!r}")
    if "enum" in schema:
        _require(instance in schema["enum"], f"{path}: value is not in enum")

    if isinstance(instance, dict):
        required = set(schema.get("required", []))
        _require(required <= set(instance), f"{path}: missing required properties {sorted(required - set(instance))}")
        properties = schema.get("properties", {})
        for key, value in instance.items():
            if key in properties:
                validate_instance(properties[key], value, f"{path}.{key}")
            else:
                additional = schema.get("additionalProperties", True)
                if additional is False:
                    raise ValidationError(f"{path}: unexpected property {key}")
                if isinstance(additional, dict):
                    validate_instance(additional, value, f"{path}.{key}")
    if isinstance(instance, list):
        items = schema.get("items")
        if isinstance(items, dict):
            for index, value in enumerate(instance):
                validate_instance(items, value, f"{path}[{index}]")
    if isinstance(instance, str):
        if "minLength" in schema:
            _require(len(instance) >= schema["minLength"], f"{path}: shorter than minLength")
        if "maxLength" in schema:
            _require(len(instance) <= schema["maxLength"], f"{path}: longer than maxLength")
        if "pattern" in schema:
            _require(bool(re.fullmatch(schema["pattern"], instance)), f"{path}: does not match pattern")
        if schema.get("format") == "uuid":
            _require(
                bool(re.fullmatch(r"[0-9a-fA-F-]{36}", instance)),
                f"{path}: invalid UUID",
            )
        elif schema.get("format") == "date":
            _parse_date(instance, path)
        elif schema.get("format") == "date-time":
            try:
                dt.datetime.fromisoformat(instance.replace("Z", "+00:00"))
            except ValueError as error:
                raise ValidationError(f"{path}: invalid date-time") from error
    if isinstance(instance, (int, float)) and not isinstance(instance, bool):
        if "minimum" in schema:
            _require(instance >= schema["minimum"], f"{path}: below minimum")
        if "maximum" in schema:
            _require(instance <= schema["maximum"], f"{path}: above maximum")


def validate_fixtures(catalog: dict[str, Any], manifest: dict[str, Any]) -> None:
    _require(manifest.get("schema_version") == 1, "fixture manifest schema_version must be 1")
    fixtures = manifest.get("items")
    _require(isinstance(fixtures, list) and fixtures, "fixture manifest items required")
    by_id = {item["id"]: item for item in catalog["capabilities"]}
    covered: set[tuple[str, str, str]] = set()
    for fixture in fixtures:
        capability = by_id.get(fixture.get("capability"))
        _require(capability is not None, f"fixture references unknown capability {fixture.get('capability')}")
        surface = fixture.get("surface")
        _require(surface in {"canonical", "ffi", "mcp", "cli", "grpc"}, "invalid fixture surface")
        direction = fixture.get("direction")
        _require(direction in {"input", "output"}, "invalid fixture direction")
        file_name = fixture.get("file")
        _require(isinstance(file_name, str) and file_name, "fixture file required")
        if surface == "canonical":
            schema = capability[f"{direction}_schema"]
        else:
            adapter = capability.get("adapter_schemas", {}).get(surface, {})
            schema = adapter.get(f"{direction}_schema", capability[f"{direction}_schema"])
        fixture_path = FIXTURE_MANIFEST_PATH.parent / file_name
        try:
            instance = json.loads(fixture_path.read_text())
        except (OSError, json.JSONDecodeError) as error:
            raise ValidationError(f"cannot read fixture {fixture_path}: {error}") from error
        validate_instance(schema, instance, fixture_path.name)
        covered.add((capability["id"], surface, direction))

    required: set[tuple[str, str, str]] = set()
    for capability in catalog["capabilities"]:
        for surface, schemas in capability.get("adapter_schemas", {}).items():
            for direction in schemas:
                required.add((capability["id"], surface, direction.replace("_schema", "")))
    missing = sorted(required - covered)
    _require(not missing, f"adapter schemas missing golden fixtures: {missing}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, default=CATALOG_PATH)
    args = parser.parse_args(argv)
    try:
        catalog = load_catalog(args.catalog)
        rpc_names, rpc_variants = proto_bindings()
        validate_catalog(
            catalog,
            rpc_names=rpc_names,
            rpc_variants=rpc_variants,
            core_methods=core_api_methods(),
            ffi_names=ffi_exports(),
            ffi_header_names=ffi_header_symbols(),
            mcp_dispatch_names=mcp_dispatch_tools(),
            cli_dispatch_names=cli_dispatch_names(),
        )
        validate_auxiliary_files(
            catalog,
            json.loads(MIGRATION_PATH.read_text()),
            json.loads(UI_EXCEPTIONS_PATH.read_text()),
        )
        validate_fixtures(catalog, json.loads(FIXTURE_MANIFEST_PATH.read_text()))
    except (ValidationError, OSError, json.JSONDecodeError) as error:
        print(f"Capability catalog check failed: {error}", file=sys.stderr)
        return 1
    print(
        "Capability catalog check passed: "
        f"{len(catalog['capabilities'])} capabilities, {len(rpc_names)} RPCs."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
