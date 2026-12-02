#!/usr/bin/env python3
"""Fail closed when a business surface is absent from the capability ledger."""

from __future__ import annotations

import argparse
import importlib.util
import json
import re
import sys
from pathlib import Path
from typing import Any, Iterable

ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = Path("capabilities/catalog.v1.json")
MIGRATION_PATH = Path("capabilities/migration.v1.json")
UI_MAP_PATH = Path("capabilities/ui-map.v1.json")
ADAPTER_UTILITIES_PATH = Path("capabilities/adapter-utilities.v1.json")
REVERSE_MANIFEST_PATH = Path("capabilities/reverse-coverage.v1.json")
PLATFORM_MANIFEST_PATH = Path("capabilities/platform-capabilities.v1.json")
MCP_RESOURCE_PATH = Path("crates/kshift-contract/src/mcp_resource.rs")
DOMAIN_PATH = Path("crates/kshift-domain/src/lib.rs")
PLAN_PATH = Path("crates/kshift-core/src/plan_depth.rs")
CLIENT_ROOT = Path("crates/kshift-client/src")
FFI_ROOT = Path("crates/kshift-ffi/src")
FFI_HEADER = Path("include/kshift_ffi.h")
CHECKER_PATH = Path("scripts/check_capability_catalog.py")


class CoverageError(ValueError):
    """Raised when reverse coverage is incomplete or ambiguous."""


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise CoverageError(message)


def _load_json(root: Path, relative: Path) -> dict[str, Any]:
    try:
        value = json.loads((root / relative).read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise CoverageError(f"cannot read {relative}: {error}") from error
    _require(isinstance(value, dict), f"{relative}: expected object")
    return value


def _checker_module(root: Path):
    spec = importlib.util.spec_from_file_location("capability_checker", root / CHECKER_PATH)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _pascal_to_snake(value: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "_", value).lower()


def rust_enum_variants(path: Path, enum_name: str) -> set[str]:
    source = path.read_text(encoding="utf-8")
    marker = f"pub enum {enum_name} {{"
    start = source.find(marker)
    _require(start >= 0, f"{path}: enum {enum_name} not found")
    index = start + len(marker)
    depth = 1
    end = index
    while end < len(source) and depth:
        if source[end] == "{":
            depth += 1
        elif source[end] == "}":
            depth -= 1
        end += 1
    _require(depth == 0, f"{path}: enum {enum_name} is unterminated")
    body = source[index : end - 1]
    variants = re.findall(r"(?m)^\s+([A-Z][A-Za-z0-9_]*)\s*(?:\{|,|\()", body)
    return {_pascal_to_snake(value) for value in variants}


def client_methods(root: Path) -> set[str]:
    names: set[str] = set()
    for path in (root / CLIENT_ROOT).glob("*.rs"):
        names.update(
            re.findall(
                r"\bpub\s+async\s+fn\s+([a-z_][a-z0-9_]*)\s*\(",
                path.read_text(encoding="utf-8"),
            )
        )
    return names


def mcp_resource_capabilities(root: Path) -> set[str]:
    source = (root / MCP_RESOURCE_PATH).read_text(encoding="utf-8")
    return set(re.findall(r'capability_id:\s*"([^"]+)"', source))


def ffi_headers(root: Path) -> set[Path]:
    return {
        path.relative_to(root)
        for path in root.rglob("kshift_ffi.h")
        if ".git" not in path.parts
    }


def catalog_index(catalog: dict[str, Any]) -> tuple[dict[str, dict[str, Any]], dict[str, Any]]:
    capabilities = catalog.get("capabilities")
    _require(isinstance(capabilities, list) and capabilities, "catalog capabilities required")
    by_id = {item["id"]: item for item in capabilities}
    return by_id, by_id


def _bound(catalog: dict[str, Any], surface: str, field: str | None = None) -> set[str]:
    values: set[str] = set()
    for capability in catalog["capabilities"]:
        binding = capability.get("bindings", {}).get(surface)
        if isinstance(binding, str):
            value = binding
        elif isinstance(binding, dict):
            value = binding.get(field)
        else:
            value = None
        if isinstance(value, str):
            values.add(value)
    return values


def validate_inventory(
    *,
    catalog: dict[str, Any],
    migration: dict[str, Any],
    reverse_manifest: dict[str, Any],
    adapter_utilities: dict[str, Any],
    rpc_names: set[str],
    rpc_variants: dict[str, set[str]],
    domain_commands: set[str],
    plan_commands: set[str],
    clients: set[str],
    ffi_symbols: set[str],
    ffi_header_symbols: set[str],
    headers: set[Path],
    mcp_tools: set[str],
    mcp_resources: set[str],
) -> dict[str, int]:
    by_id = {item["id"]: item for item in catalog["capabilities"]}
    known_gaps = sorted(
        capability_id
        for capability_id, capability in by_id.items()
        if capability.get("status") == "known_gap"
    )
    _require(not known_gaps, f"known_gap must be zero: {known_gaps}")

    utility_items = adapter_utilities.get("items")
    _require(isinstance(utility_items, list), "adapter utilities items required")
    utility_symbols: dict[str, set[str]] = {"ffi": set(), "client": set()}
    for item in utility_items:
        _require(isinstance(item, dict), "adapter utility entry must be object")
        _require(item.get("class") == "local_utility", "adapter utility class must be local_utility")
        surface = item.get("surface")
        symbol = item.get("symbol")
        _require(surface in utility_symbols, f"adapter utility has invalid surface {surface!r}")
        _require(isinstance(symbol, str) and symbol, "adapter utility symbol required")
        _require(symbol not in utility_symbols[surface], f"duplicate adapter utility {surface}:{symbol}")
        utility_symbols[surface].add(symbol)

    bound_ffi = _bound(catalog, "ffi_symbol", "symbol")
    overlap = sorted(bound_ffi & utility_symbols["ffi"])
    _require(not overlap, f"FFI symbols cannot be both business and utility: {overlap}")
    unclassified_ffi = sorted(ffi_symbols - bound_ffi - utility_symbols["ffi"])
    _require(not unclassified_ffi, f"unclassified FFI exports: {unclassified_ffi}")

    bound_clients = _bound(catalog, "client", "method")
    overlap = sorted(bound_clients & utility_symbols["client"])
    _require(not overlap, f"client methods cannot be both business and utility: {overlap}")
    unclassified_clients = sorted(clients - bound_clients - utility_symbols["client"])
    _require(not unclassified_clients, f"unclassified client methods: {unclassified_clients}")

    bound_rpcs = _bound(catalog, "grpc", "rpc")
    unclassified_rpcs = sorted(rpc_names - bound_rpcs)
    _require(not unclassified_rpcs, f"unclassified RPCs: {unclassified_rpcs}")
    known_variants = _variant_values(catalog)
    for rpc, variants in rpc_variants.items():
        unbound = sorted(variants - known_variants)
        _require(not unbound, f"{rpc}: unclassified command variants {unbound}")

    domain_aliases = reverse_manifest.get("command_aliases")
    _require(isinstance(domain_aliases, dict), "reverse manifest command_aliases required")
    bound_commands = _variant_values(catalog)
    unclassified_domain = sorted(
        command for command in domain_commands if command not in bound_commands
    )
    _require(not unclassified_domain, f"unclassified domain commands: {unclassified_domain}")
    for command in plan_commands:
        alias = domain_aliases.get(f"plan.{command}")
        _require(alias in by_id, f"plan command {command} has no capability alias")
        _require(
            by_id[alias].get("exposure", {}).get("core") in {"active", "derived", "planned"},
            f"plan command {command} must bind to an explicit Core exposure",
        )

    bound_tools = _bound(catalog, "mcp_tool")
    forbidden_tools = reverse_manifest.get("mcp_forbidden_tools")
    _require(isinstance(forbidden_tools, dict), "reverse manifest mcp_forbidden_tools required")
    for tool in mcp_tools:
        if tool in bound_tools:
            continue
        capability_id = forbidden_tools.get(tool)
        _require(capability_id in by_id, f"unclassified MCP tool: {tool}")
        _require(
            by_id[capability_id]["exposure"]["mcp"] != "active",
            f"MCP tool {tool} is active without catalog binding",
        )

    for capability_id in mcp_resources:
        capability = by_id.get(capability_id)
        _require(capability is not None, f"MCP resource references unknown capability {capability_id}")
        _require(
            capability["exposure"]["mcp"] in {"active", "derived"},
            f"MCP resource capability {capability_id} is not active for MCP",
        )

    _require(
        headers == {Path("include/kshift_ffi.h")},
        f"FFI header must have exactly one source: {sorted(map(str, headers))}",
    )
    _require(
        ffi_header_symbols == ffi_symbols,
        "FFI header/export drift: "
        f"missing={sorted(ffi_symbols - ffi_header_symbols)} "
        f"extra={sorted(ffi_header_symbols - ffi_symbols)}",
    )

    entries = migration.get("items")
    _require(isinstance(entries, list), "migration items required")
    _require(
        {item.get("capability") for item in entries} == set(by_id),
        "migration ledger must cover every capability exactly once",
    )
    for entry in entries:
        capability_id = entry.get("capability")
        _require(
            entry.get("state") == by_id[capability_id]["status"],
            f"{capability_id}: migration state drift",
        )
        sources = entry.get("sources")
        _require(
            isinstance(sources, list) and sources and all(isinstance(item, str) and item for item in sources),
            f"{capability_id}: migration sources required",
        )
        _require(entry.get("next_step"), f"{capability_id}: migration next_step required")

    return {
        "capabilities": len(by_id),
        "rpcs": len(rpc_names),
        "commands": len(domain_commands) + len(plan_commands),
        "client_methods": len(clients),
        "ffi_symbols": len(ffi_symbols),
        "utilities": len(utility_items),
        "mcp_tools": len(mcp_tools),
        "mcp_resources": len(mcp_resources),
    }


def _variant_values(catalog: dict[str, Any]) -> set[str]:
    return {
        value
        for capability in catalog["capabilities"]
        if isinstance((value := capability.get("bindings", {}).get("command_variant")), str)
    }


def load_inputs(root: Path) -> dict[str, Any]:
    checker = _checker_module(root)
    catalog = _load_json(root, CATALOG_PATH)
    migration = _load_json(root, MIGRATION_PATH)
    reverse_manifest = _load_json(root, REVERSE_MANIFEST_PATH)
    adapter_utilities = _load_json(root, ADAPTER_UTILITIES_PATH)
    _load_json(root, UI_MAP_PATH)
    _load_json(root, PLATFORM_MANIFEST_PATH)
    rpc_names, rpc_variants = checker.proto_bindings(root / "proto")
    return {
        "catalog": catalog,
        "migration": migration,
        "reverse_manifest": reverse_manifest,
        "adapter_utilities": adapter_utilities,
        "rpc_names": rpc_names,
        "rpc_variants": rpc_variants,
        "domain_commands": rust_enum_variants(root / DOMAIN_PATH, "Command"),
        "plan_commands": rust_enum_variants(root / PLAN_PATH, "PlanCommand"),
        "clients": client_methods(root),
        "ffi_symbols": checker.ffi_exports(root / FFI_ROOT),
        "ffi_header_symbols": checker.ffi_header_symbols(root / FFI_HEADER),
        "headers": ffi_headers(root),
        "mcp_tools": checker.mcp_dispatch_tools(root / checker.MCP_PROTOCOL_PATH),
        "mcp_resources": mcp_resource_capabilities(root),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args(argv)
    root = args.root.resolve()
    try:
        summary = validate_inventory(**load_inputs(root))
    except (CoverageError, OSError, json.JSONDecodeError) as error:
        print(f"Reverse coverage check failed: {error}", file=sys.stderr)
        return 1
    print(
        "Reverse coverage check passed: "
        f"{summary['capabilities']} capabilities, {summary['rpcs']} RPCs, "
        f"{summary['commands']} command variants, {summary['client_methods']} client methods, "
        f"{summary['ffi_symbols']} FFI symbols, {summary['utilities']} utilities."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
