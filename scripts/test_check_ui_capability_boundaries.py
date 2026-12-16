#!/usr/bin/env python3
"""Positive and negative tests for UI capability boundary governance."""

from __future__ import annotations

import copy
import datetime as dt
import importlib.util
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "check_ui_capability_boundaries",
    ROOT / "scripts" / "check_ui_capability_boundaries.py",
)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
FIXTURES = ROOT / "capabilities" / "fixtures" / "ui-gates"
TODAY = dt.date(2026, 12, 1)


class UiCapabilityBoundaryTests(unittest.TestCase):
    def setUp(self) -> None:
        self.ui_map = json.loads((ROOT / "capabilities" / "ui-map.v1.json").read_text(encoding="utf-8"))

    def validate_fixture(self, name: str) -> None:
        MODULE.validate_repository(FIXTURES / name, today=TODAY)

    def test_repository_mapping_is_valid(self) -> None:
        platforms, mappings, exceptions = MODULE.validate_repository(ROOT, today=TODAY)
        self.assertEqual(platforms, 2)
        self.assertGreaterEqual(mappings, 15)
        self.assertGreaterEqual(exceptions, 3)

    def test_direct_client_import_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "directly imports forbidden module KshiftClient"):
            self.validate_fixture("direct-client-import")

    def test_swift_urlsession_shared_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "forbidden source pattern 'URLSession'"):
            self.validate_fixture("swift-urlsession-shared")

    def test_rust_absolute_client_use_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "directly uses forbidden module kshift_client"):
            self.validate_fixture("rust-absolute-client-use")

    def test_unregistered_capability_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "unregistered capability"):
            self.validate_fixture("unknown-capability")

    def test_direct_cargo_client_dependency_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "forbidden dependencies"):
            self.validate_fixture("direct-cargo-client")

    def test_workspace_client_dependency_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "forbidden dependencies"):
            self.validate_fixture("workspace-client-dependency")

    def test_workspace_client_alias_dependency_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "forbidden dependencies"):
            self.validate_fixture("workspace-client-alias")

    def test_missing_dependency_policy_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "dependency policy forbidden_rust_modules is required"):
            self.validate_fixture("missing-dependency-policy")

    def test_missing_source_pattern_policy_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "dependency policy forbidden_swift_source_patterns is required"):
            self.validate_fixture("missing-source-pattern-policy")

    def test_replaced_core_policy_token_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "missing required tokens"):
            self.validate_fixture("replaced-core-policy-token")

    def test_missing_import_core_token_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "missing required tokens"):
            self.validate_fixture("missing-import-core-token")

    def test_every_canonical_policy_token_is_required(self) -> None:
        for platform_id, policies in MODULE.REQUIRED_POLICY_TOKENS.items():
            for policy, tokens in policies.items():
                for token in tokens:
                    with self.subTest(platform=platform_id, policy=policy, token=token):
                        ui_map = copy.deepcopy(self.ui_map)
                        platform = next(item for item in ui_map["platforms"] if item["id"] == platform_id)
                        platform[policy].remove(token)
                        with self.assertRaisesRegex(MODULE.ValidationError, "missing required tokens"):
                            MODULE.validate_platforms(ROOT, ui_map)

    def test_extra_policy_token_fails(self) -> None:
        ui_map = copy.deepcopy(self.ui_map)
        platform = next(item for item in ui_map["platforms"] if item["id"] == "shared-swiftui")
        platform["forbidden_swift_imports"].append("UnexpectedTransport")
        with self.assertRaisesRegex(MODULE.ValidationError, "unexpected tokens"):
            MODULE.validate_platforms(ROOT, ui_map)

    def test_exposure_mapping_mismatch_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "not UI active/derived"):
            self.validate_fixture("exposure-mismatch")

    def test_ui_active_capability_without_mapping_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "UI-active capabilities need mappings"):
            self.validate_fixture("ui-active-unmapped")

    def test_move_mapping_rejects_update_adapter_branch(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "required branch markers"):
            MODULE.validate_adapter_semantics(
                "swiftui.task.update.move",
                [{"marker": "case let .update(value):"}],
            )

    def test_write_mapping_requires_shared_and_ffi_adapter_sources(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "missing adapter sources"):
            MODULE.validate_write_adapter_sources(
                {"id": "task.update"},
                [{"source": "crates/kshift-ffi/src/command.rs"}]
            )

    def test_github_write_mapping_requires_github_ffi_adapter_source(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "missing adapter sources"):
            MODULE.validate_write_adapter_sources(
                {"id": "github.issue.create"},
                [{"source": "crates/kshift-ffi/src/command.rs"}]
            )

    def test_workflow_write_requires_confirmation_and_its_own_ffi_symbol(self) -> None:
        capability = {
            "id": "workflow.transition.execute",
            "bindings": {"ffi_symbol": {"symbol": "kshift_client_execute_workflow_transition"}},
        }
        evidence = [
            {"source": source, "marker": "kshift_client_execute_workflow_transition"}
            for source in MODULE.WORKFLOW_WRITE_ADAPTER_REQUIRED_SOURCES
        ]
        with self.assertRaisesRegex(MODULE.ValidationError, "requires explicit confirmation"):
            MODULE.validate_write_adapter_sources(capability, evidence)
        capability["confirmation"] = {"ui": "required"}
        MODULE.validate_write_adapter_sources(capability, evidence)
        with self.assertRaisesRegex(MODULE.ValidationError, "missing workflow FFI symbol"):
            MODULE.validate_write_adapter_sources(capability, [
                {**entry, "marker": "kshift_client_preview_workflow_transition"} for entry in evidence
            ])

    def test_ffi_marker_must_match_catalog_command_variant(self) -> None:
        capability = {"id": "task.update", "bindings": {"command_variant": "update_task"}}
        with self.assertRaisesRegex(MODULE.ValidationError, "command token update_task"):
            MODULE.validate_ffi_command_marker(
                capability,
                [{"source": "crates/kshift-ffi/src/command.rs", "marker": "create_task"}],
            )

    def test_unmapped_swiftui_command_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "unmapped SwiftUI command"):
            self.validate_fixture("unmapped-command")

    def test_expired_exception_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "review_by is expired"):
            self.validate_fixture("expired-exception")

    def test_exception_with_network_marker_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "network/persistence/business markers"):
            self.validate_fixture("exception-network-marker")

    def test_exception_with_business_helper_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "network/persistence/business markers"):
            self.validate_fixture("exception-business-helper")

    def test_exception_outside_platform_root_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "surface is outside"):
            self.validate_fixture("exception-outside-root")


if __name__ == "__main__":
    unittest.main()
