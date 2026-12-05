#!/usr/bin/env python3
"""Positive and negative tests for reverse capability coverage."""

from __future__ import annotations

import copy
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "check_reverse_coverage", ROOT / "scripts" / "check_reverse_coverage.py"
)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class ReverseCoverageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.base = MODULE.load_inputs(ROOT)

    def validate(self, **overrides) -> dict[str, int]:
        inputs = copy.deepcopy(self.base)
        inputs.update(overrides)
        return MODULE.validate_inventory(**inputs)

    def test_valid_inventory_passes(self) -> None:
        summary = self.validate()
        self.assertGreater(summary["capabilities"], 0)
        self.assertEqual(summary["rpcs"], 39)

    def test_unknown_rpc_fails(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["rpc_names"] = set(inputs["rpc_names"]) | {"UnregisteredRpc"}
        with self.assertRaisesRegex(MODULE.CoverageError, "unclassified RPCs"):
            MODULE.validate_inventory(**inputs)

    def test_unknown_command_variant_fails(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["domain_commands"] = set(inputs["domain_commands"]) | {"unregistered_command"}
        with self.assertRaisesRegex(MODULE.CoverageError, "unclassified domain commands"):
            MODULE.validate_inventory(**inputs)

    def test_unknown_client_method_fails(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["clients"] = set(inputs["clients"]) | {"unregistered_business_method"}
        with self.assertRaisesRegex(MODULE.CoverageError, "unclassified client methods"):
            MODULE.validate_inventory(**inputs)

    def test_unknown_ffi_export_fails(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["ffi_symbols"] = set(inputs["ffi_symbols"]) | {"kshift_unregistered_business_export"}
        inputs["ffi_header_symbols"] = set(inputs["ffi_header_symbols"]) | {
            "kshift_unregistered_business_export"
        }
        with self.assertRaisesRegex(MODULE.CoverageError, "unclassified FFI exports"):
            MODULE.validate_inventory(**inputs)

    def test_unknown_mcp_tool_fails(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["mcp_tools"] = set(inputs["mcp_tools"]) | {"unregistered_write_tool"}
        with self.assertRaisesRegex(MODULE.CoverageError, "unclassified MCP tool"):
            MODULE.validate_inventory(**inputs)

    def test_known_gap_fails(self) -> None:
        inputs = copy.deepcopy(self.base)
        capability = inputs["catalog"]["capabilities"][0]
        capability["status"] = "known_gap"
        with self.assertRaisesRegex(MODULE.CoverageError, "known_gap"):
            MODULE.validate_inventory(**inputs)

    def test_ffi_header_duplicate_fails(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["headers"] = set(inputs["headers"]) | {
            Path("crates/kshift-ffi/include/kshift_ffi.h")
        }
        with self.assertRaisesRegex(MODULE.CoverageError, "exactly one source"):
            MODULE.validate_inventory(**inputs)

    def test_migration_source_required(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["migration"]["items"][0].pop("sources", None)
        with self.assertRaisesRegex(MODULE.CoverageError, "migration sources required"):
            MODULE.validate_inventory(**inputs)

    def test_plan_alias_required(self) -> None:
        inputs = copy.deepcopy(self.base)
        inputs["reverse_manifest"]["command_aliases"].pop("plan.set_parent")
        with self.assertRaisesRegex(MODULE.CoverageError, "plan command set_parent"):
            MODULE.validate_inventory(**inputs)


if __name__ == "__main__":
    unittest.main()
