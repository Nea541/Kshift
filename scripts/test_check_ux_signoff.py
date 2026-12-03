#!/usr/bin/env python3
"""Negative tests for the #197 UX sign-off decision-pack validator."""

from __future__ import annotations

import copy
import unittest

import check_ux_signoff as checker


class UxSignoffValidationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = checker.load_json(checker.MANIFEST_PATH)

    def assert_rejected(self, function, payload, message: str) -> None:  # type: ignore[no-untyped-def]
        with self.assertRaisesRegex(checker.CheckError, message):
            function(payload)

    def test_reference_lists_are_mandatory_and_exact(self) -> None:
        cases = (
            ("documentation", "documentation references"),
            ("json_files", "JSON references"),
            ("hash_manifests", "hash manifests"),
        )
        for key, message in cases:
            with self.subTest(key=key):
                manifest = copy.deepcopy(self.manifest)
                manifest[key] = []
                self.assert_rejected(checker.validate_reference_lists, manifest, message)

    def test_screenshot_ids_cannot_be_duplicated(self) -> None:
        screenshots = [copy.deepcopy(self.manifest["screenshots"][0]) for _ in range(9)]
        self.assert_rejected(checker.validate_screenshot_mapping, screenshots, "screenshot IDs")

    def test_expected_screenshot_ids_require_unique_paths(self) -> None:
        by_id = {shot["id"]: copy.deepcopy(shot) for shot in self.manifest["screenshots"]}
        first_path = by_id["WIN-BOARD"]["path"]
        screenshots = []
        for shot_id in checker.EXPECTED_SCREENSHOTS:
            shot = by_id[shot_id]
            shot["path"] = first_path
            screenshots.append(shot)
        self.assert_rejected(checker.validate_screenshot_mapping, screenshots, "paths must be unique")

    def test_missing_hash_row_replaced_by_duplicate_fails(self) -> None:
        self.assert_rejected(
            lambda paths: checker.validate_hash_inventory_paths(paths, ["./README.md", "./manifest.json"]),
            ["./manifest.json", "./manifest.json"],
            "duplicate paths",
        )

    def test_hash_inventory_cannot_be_reduced(self) -> None:
        self.assert_rejected(
            lambda paths: checker.validate_hash_inventory_paths(paths, ["./one", "./two"]),
            ["./one"],
            "expected file set",
        )

    def test_release_decision_must_stay_on_173(self) -> None:
        manifest = copy.deepcopy(self.manifest)
        manifest["release_decision"]["issue"] = 999
        self.assert_rejected(checker.validate_boundaries, manifest, "#173")

    def test_windows_provenance_mutations_fail(self) -> None:
        mutations = (
            ("evidence_run", 1),
            ("post_merge_exe_sha256", "0" * 64),
        )
        for key, value in mutations:
            with self.subTest(key=key):
                manifest = copy.deepcopy(self.manifest)
                manifest["windows"][key] = value
                self.assert_rejected(checker.validate_provenance, manifest, f"Windows provenance mismatch for {key}")

    def test_signer_name_and_timestamp_fields_are_required(self) -> None:
        record = copy.deepcopy(self.manifest["human_signoff_record"])
        record["fields"] = [field for field in record["fields"] if field not in {"signer_name_or_handle", "signed_at_iso8601"}]
        self.assert_rejected(checker.validate_human_signoff_fields, record, "human sign-off fields")

    def test_committed_pack_still_passes_pure_validators(self) -> None:
        checker.validate_boundaries(self.manifest)
        checker.validate_reference_lists(self.manifest)
        checker.load_expected_inventory()
        checker.validate_screenshot_mapping(self.manifest["screenshots"])
        checker.validate_provenance(self.manifest)
        checker.validate_human_signoff_fields(self.manifest["human_signoff_record"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
