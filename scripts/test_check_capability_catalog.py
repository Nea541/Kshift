#!/usr/bin/env python3
"""Negative tests for the capability catalog checker."""

from __future__ import annotations

import copy
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "check_capability_catalog", ROOT / "scripts" / "check_capability_catalog.py"
)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class CapabilityCatalogCheckTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.base = MODULE.load_catalog()
        cls.rpc_names, cls.rpc_variants = MODULE.proto_bindings()
        cls.core_methods = MODULE.core_api_methods()
        cls.ffi_names = MODULE.ffi_exports()
        cls.ffi_header_names = MODULE.ffi_header_symbols()
        cls.mcp_dispatch_names = MODULE.mcp_dispatch_tools()
        cls.cli_dispatch_names = MODULE.cli_dispatch_names()
        cls.migration = MODULE.json.loads(MODULE.MIGRATION_PATH.read_text())
        cls.ui_exceptions = MODULE.json.loads(MODULE.UI_EXCEPTIONS_PATH.read_text())
        cls.fixture_manifest = MODULE.json.loads(MODULE.FIXTURE_MANIFEST_PATH.read_text())

    def validate(self, catalog: dict) -> None:
        MODULE.validate_catalog(
            catalog,
            rpc_names=self.rpc_names,
            rpc_variants=self.rpc_variants,
            core_methods=self.core_methods,
            ffi_names=self.ffi_names,
            ffi_header_names=self.ffi_header_names,
            mcp_dispatch_names=self.mcp_dispatch_names,
            cli_dispatch_names=self.cli_dispatch_names,
        )

    def capability(self, catalog: dict, cap_id: str) -> dict:
        return next(item for item in catalog["capabilities"] if item["id"] == cap_id)

    def test_base_catalog_and_fixtures_are_valid(self) -> None:
        self.validate(copy.deepcopy(self.base))
        MODULE.validate_auxiliary_files(
            copy.deepcopy(self.base),
            copy.deepcopy(self.migration),
            copy.deepcopy(self.ui_exceptions),
        )
        MODULE.validate_fixtures(copy.deepcopy(self.base), copy.deepcopy(self.fixture_manifest))

    def test_workspace_capabilities_use_honest_auth_and_adapter_exposure(self) -> None:
        write_ids = [
            "workspace.create",
            "workspace.update",
            "workspace.member.upsert",
            "workspace.member.remove",
            "workspace.project.create",
        ]
        for cap_id in write_ids:
            capability = self.capability(self.base, cap_id)
            self.assertEqual(capability["exposure"]["mcp"], "forbidden", cap_id)
            self.assertEqual(capability["exposure"]["cli"], "not_applicable", cap_id)
            self.assertNotEqual(capability["auth"], "project_admin", cap_id)

        for cap_id in ["workspace.create", "workspace.update", "workspace.member.upsert", "workspace.member.remove"]:
            self.assertIn(
                self.capability(self.base, cap_id)["exposure"]["ui"],
                {"active", "derived"},
                cap_id,
            )
        # SwiftUI (#460) implements Workspace-scoped project creation; keep the
        # capability UI exposure active while Windows (#461) remains platform-scoped.
        self.assertIn(
            self.capability(self.base, "workspace.project.create")["exposure"]["ui"],
            {"active", "derived"},
            "workspace.project.create",
        )

        for cap_id in ["workspace.list", "workspace.projects.list"]:
            capability = self.capability(self.base, cap_id)
            self.assertEqual(capability["exposure"]["mcp"], "active", cap_id)
            self.assertEqual(capability["exposure"]["cli"], "active", cap_id)
            self.assertIn(capability["exposure"]["ui"], {"active", "derived"}, cap_id)

        for cap_id in ["workspace.snapshot", "workspace.member_candidates.search"]:
            capability = self.capability(self.base, cap_id)
            self.assertEqual(capability["exposure"]["mcp"], "not_applicable", cap_id)
            self.assertEqual(capability["exposure"]["cli"], "not_applicable", cap_id)
            self.assertIn(capability["exposure"]["ui"], {"active", "derived"}, cap_id)

        self.assertEqual(
            self.capability(self.base, "project.member.add")["auth"],
            "project_member_manager",
        )
        self.assertEqual(
            self.capability(self.base, "project.create")["auth"],
            "authenticated",
        )

    def test_invite_link_and_apple_identity_capabilities_keep_security_boundaries(self) -> None:
        for cap_id in [
            "workspace.invite_link.accept",
            "workspace.invite_link.create",
            "workspace.invite_link.list",
            "workspace.invite_link.revoke",
            "identity.apple.sign_in",
        ]:
            capability = self.capability(self.base, cap_id)
            self.assertEqual(capability["exposure"]["mcp"], "forbidden", cap_id)
            self.assertEqual(capability["exposure"]["cli"], "not_applicable", cap_id)
            self.assertEqual(capability["exposure"]["ui"], "planned", cap_id)
            self.assertEqual(capability["exposure"]["client"], "active", cap_id)
            self.assertEqual(capability["exposure"]["ffi"], "active", cap_id)

        self.assertEqual(
            self.capability(self.base, "identity.apple.sign_in")["auth"],
            "apple_authentication",
        )
        self.assertEqual(
            self.capability(self.base, "workspace.invite_link.accept")["auth"],
            "authenticated",
        )
        for cap_id in ["workspace.invite_link.create", "workspace.invite_link.revoke"]:
            self.assertEqual(
                self.capability(self.base, cap_id)["auth"],
                "workspace_owner_or_admin",
                cap_id,
            )

    def test_github_source_output_accepts_legacy_and_additive_comment_fields(self) -> None:
        schema = self.capability(self.base, "github.source.get")["output_schema"]
        legacy = {
            "object": {},
            "body_markdown": "Original body",
            "body_is_truncated": False,
            "comments": [{"body_markdown": "Original comment", "provider_position": 0}],
            "permission": {},
        }
        MODULE.validate_instance(schema, legacy)

        for source_url in ("https://github.com/o/r/discussions/1#discussioncomment-1", None):
            with self.subTest(source_url=source_url):
                current = copy.deepcopy(legacy)
                current["comments_are_truncated"] = True
                current["comments"][0]["source_url"] = source_url
                MODULE.validate_instance(schema, current)

        with self.assertRaisesRegex(MODULE.ValidationError, "comments_are_truncated"):
            MODULE.validate_instance(schema, dict(legacy, comments_are_truncated="true"))
        invalid_comment = dict(legacy["comments"][0], source_url=123)
        with self.assertRaisesRegex(MODULE.ValidationError, "source_url"):
            MODULE.validate_instance(schema, dict(legacy, comments=[invalid_comment]))

    def test_duplicate_id_fails(self) -> None:
        catalog = copy.deepcopy(self.base)
        catalog["capabilities"][1]["id"] = catalog["capabilities"][0]["id"]
        with self.assertRaisesRegex(MODULE.ValidationError, "ids must be unique"):
            self.validate(catalog)

    def test_unknown_rpc_fails(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["grpc"]["rpc"] = "UnknownRpc"
        with self.assertRaisesRegex(MODULE.ValidationError, "unknown gRPC RPC"):
            self.validate(catalog)

    def test_variant_must_belong_to_bound_rpc(self) -> None:
        catalog = copy.deepcopy(self.base)
        update = self.capability(catalog, "task.update")
        update["bindings"]["grpc"]["rpc"] = "ListProjects"
        with self.assertRaisesRegex(MODULE.ValidationError, "does not carry command variant"):
            self.validate(catalog)

    def test_unexpected_variant_on_non_command_rpc_fails(self) -> None:
        catalog = copy.deepcopy(self.base)
        project_list = self.capability(catalog, "project.list")
        project_list["bindings"]["command_variant"] = "update_task"
        with self.assertRaisesRegex(MODULE.ValidationError, "does not carry command variants"):
            self.validate(catalog)

    def test_unknown_core_method_fails(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["core_api"]["method"] = "missing"
        with self.assertRaisesRegex(MODULE.ValidationError, "unknown Core API method"):
            self.validate(catalog)

    def test_active_grpc_exposure_requires_binding(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["grpc"] = None
        with self.assertRaisesRegex(MODULE.ValidationError, "active gRPC exposure needs an RPC"):
            self.validate(catalog)

    def test_active_client_exposure_requires_binding(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["client"] = None
        with self.assertRaisesRegex(MODULE.ValidationError, "active client exposure needs a method"):
            self.validate(catalog)

    def test_active_core_exposure_requires_binding(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["core_api"] = None
        with self.assertRaisesRegex(MODULE.ValidationError, "active Core exposure needs a method"):
            self.validate(catalog)

    def test_core_command_must_match_variant(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "task.update")["bindings"]["core_api"]["command"] = "typo"
        with self.assertRaisesRegex(MODULE.ValidationError, "Core command binding must match"):
            self.validate(catalog)

    def test_unknown_ffi_symbol_fails(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["ffi_symbol"]["symbol"] = "missing"
        with self.assertRaisesRegex(MODULE.ValidationError, "unknown FFI export"):
            self.validate(catalog)

    def test_ffi_symbol_must_be_in_header(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["ffi_symbol"]["symbol"] = "kshift_not_in_header"
        with self.assertRaisesRegex(MODULE.ValidationError, "unknown FFI export"):
            self.validate(catalog)

    def test_active_ffi_exposure_requires_binding(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "project.list")["bindings"]["ffi_symbol"] = None
        with self.assertRaisesRegex(MODULE.ValidationError, "active FFI exposure needs a symbol"):
            self.validate(catalog)

    def test_mcp_write_exposure_fails(self) -> None:
        catalog = copy.deepcopy(self.base)
        update = self.capability(catalog, "task.update")
        update["exposure"]["mcp"] = "active"
        update["bindings"]["mcp_tool"] = "update_task"
        with self.assertRaisesRegex(MODULE.ValidationError, "MCP must remain read-only"):
            self.validate(catalog)

    def test_automation_workload_requires_policy_confirmation(self) -> None:
        catalog = copy.deepcopy(self.base)
        execute = self.capability(catalog, "workflow.transition.automation.execute")
        execute["confirmation"]["automation"] = "not_applicable"
        with self.assertRaisesRegex(MODULE.ValidationError, "policy confirmation metadata"):
            self.validate(catalog)

    def test_automation_workload_cannot_use_interactive_confirmation(self) -> None:
        catalog = copy.deepcopy(self.base)
        execute = self.capability(catalog, "workflow.transition.automation.execute")
        execute["confirmation"]["ui"] = "required"
        with self.assertRaisesRegex(MODULE.ValidationError, "cannot require interactive confirmation"):
            self.validate(catalog)

    def test_automation_workload_mcp_must_be_forbidden(self) -> None:
        catalog = copy.deepcopy(self.base)
        execute = self.capability(catalog, "workflow.transition.automation.execute")
        execute["exposure"]["mcp"] = "planned"
        with self.assertRaisesRegex(MODULE.ValidationError, "must not be exposed through MCP"):
            self.validate(catalog)

    def test_mcp_tool_requires_dispatch_arm(self) -> None:
        catalog = copy.deepcopy(self.base)
        self.capability(catalog, "task.get")["bindings"]["mcp_tool"] = "get_task_v2"
        with self.assertRaisesRegex(MODULE.ValidationError, "MCP tool has no dispatch arm"):
            self.validate(catalog)

    def test_active_cli_requires_dispatch(self) -> None:
        catalog = copy.deepcopy(self.base)
        project_list = self.capability(catalog, "project.list")
        project_list["exposure"]["cli"] = "active"
        project_list["bindings"]["cli_dispatch"] = None
        with self.assertRaisesRegex(MODULE.ValidationError, "active CLI binding needs dispatch"):
            self.validate(catalog)

    def test_active_cli_dispatch_must_exist(self) -> None:
        catalog = copy.deepcopy(self.base)
        project_list = self.capability(catalog, "project.list")
        project_list["bindings"]["cli_dispatch"] = "project.missing"
        with self.assertRaisesRegex(MODULE.ValidationError, "no typed dispatch"):
            self.validate(catalog)

    def test_active_cli_dispatch_must_match_capability_id(self) -> None:
        catalog = copy.deepcopy(self.base)
        project_overview = self.capability(catalog, "project.overview")
        project_overview["bindings"]["cli_dispatch"] = "project.list"
        with self.assertRaisesRegex(
            MODULE.ValidationError,
            "CLI dispatch must equal capability id",
        ):
            self.validate(catalog)

    def _temporary_known_gap(self, catalog: dict) -> dict:
        gap = self.capability(catalog, "project.overview")
        gap["status"] = "known_gap"
        gap["exposure"]["core"] = "forbidden"
        gap["known_gap"] = {
            "owner": "@wyz541",
            "reason": "temporary negative-test gap",
            "review_by": "2026-12-20",
        }
        return gap

    def test_known_gap_requires_metadata(self) -> None:
        catalog = copy.deepcopy(self.base)
        gap = self._temporary_known_gap(catalog)
        gap["known_gap"] = None
        with self.assertRaisesRegex(MODULE.ValidationError, "known_gap metadata required"):
            self.validate(catalog)

    def test_known_gap_review_window_is_bounded(self) -> None:
        catalog = copy.deepcopy(self.base)
        gap = self._temporary_known_gap(catalog)
        gap["known_gap"]["review_by"] = "2099-01-01"
        with self.assertRaisesRegex(MODULE.ValidationError, "known_gap review_by exceeds 180 days"):
            self.validate(catalog)

    def test_adapter_schema_requires_golden_fixture(self) -> None:
        manifest = copy.deepcopy(self.fixture_manifest)
        manifest["items"] = [
            item
            for item in manifest["items"]
            if not (
                item["capability"] == "task.update"
                and item["surface"] == "ffi"
                and item["direction"] == "input"
            )
        ]
        with self.assertRaisesRegex(MODULE.ValidationError, "missing golden fixtures"):
            MODULE.validate_fixtures(self.base, manifest)

    def test_migration_must_cover_every_capability(self) -> None:
        migration = copy.deepcopy(self.migration)
        migration["items"].pop()
        with self.assertRaisesRegex(MODULE.ValidationError, "cover every catalog capability"):
            MODULE.validate_auxiliary_files(self.base, migration, self.ui_exceptions)

    def test_migration_state_must_match_catalog(self) -> None:
        migration = copy.deepcopy(self.migration)
        migration["items"][0]["state"] = "planned"
        with self.assertRaisesRegex(MODULE.ValidationError, "migration state must match catalog status"):
            MODULE.validate_auxiliary_files(self.base, migration, self.ui_exceptions)

    def test_migration_review_window_is_bounded(self) -> None:
        migration = copy.deepcopy(self.migration)
        migration["items"][0]["review_by"] = "2099-01-01"
        with self.assertRaisesRegex(MODULE.ValidationError, "exceeds 180 days"):
            MODULE.validate_auxiliary_files(self.base, migration, self.ui_exceptions)

    def test_ui_exception_cannot_own_business_state(self) -> None:
        exceptions = copy.deepcopy(self.ui_exceptions)
        exceptions["items"].append(
            {
                "id": "ui.business",
                "platform": "shared-swiftui",
                "surface": "Sources/KshiftUI",
                "kind": "ephemeral",
                "reason": "test",
                "contains_business_state": True,
                "owner": "@wyz541",
                "verification": "tests",
                "review_by": "2027-03-01",
            }
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "must not contain business state"):
            MODULE.validate_auxiliary_files(self.base, self.migration, exceptions)

    def test_ui_exception_requires_reason_and_review_window(self) -> None:
        exceptions = copy.deepcopy(self.ui_exceptions)
        exceptions["items"].append(
            {
                "id": "ui.incomplete",
                "platform": "shared-swiftui",
                "surface": "Sources/KshiftUI",
                "kind": "ephemeral",
                "contains_business_state": False,
                "owner": "@wyz541",
                "verification": "tests",
                "review_by": "2099-01-01",
            }
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "reason required"):
            MODULE.validate_auxiliary_files(self.base, self.migration, exceptions)


if __name__ == "__main__":
    unittest.main()
