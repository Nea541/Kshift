#!/usr/bin/env python3
"""Positive and negative tests for UI capability boundary governance."""

from __future__ import annotations

import datetime as dt
import importlib.util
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

    def test_unregistered_capability_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "unregistered capability"):
            self.validate_fixture("unknown-capability")

    def test_direct_cargo_client_dependency_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "forbidden dependencies"):
            self.validate_fixture("direct-cargo-client")

    def test_exposure_mapping_mismatch_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "not UI active/derived"):
            self.validate_fixture("exposure-mismatch")

    def test_expired_exception_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "review_by is expired"):
            self.validate_fixture("expired-exception")

    def test_exception_outside_platform_root_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "surface is outside"):
            self.validate_fixture("exception-outside-root")


if __name__ == "__main__":
    unittest.main()
