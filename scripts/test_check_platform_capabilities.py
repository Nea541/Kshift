#!/usr/bin/env python3
"""Positive and negative tests for platform capability classification."""

from __future__ import annotations

import copy
import datetime as dt
import importlib.util
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "check_platform_capabilities",
    ROOT / "scripts" / "check_platform_capabilities.py",
)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
TODAY = dt.date(2026, 12, 18)


class PlatformCapabilityTests(unittest.TestCase):
    def setUp(self) -> None:
        self.manifest = json.loads(
            (ROOT / "capabilities" / "platform-capabilities.v1.json").read_text()
        )
        self.exceptions = json.loads(
            (ROOT / "capabilities" / "ui-exceptions.v1.json").read_text()
        )

    def validate(self, manifest=None, exceptions=None) -> tuple[int, int, int]:
        return MODULE.validate_manifest(
            ROOT,
            copy.deepcopy(manifest if manifest is not None else self.manifest),
            copy.deepcopy(exceptions if exceptions is not None else self.exceptions),
            TODAY,
        )

    def find_exception(self, exceptions, exception_id: str):
        return next(item for item in exceptions["items"] if item["id"] == exception_id)

    def find_item(self, manifest, item_id: str):
        return next(item for item in manifest["items"] if item["id"] == item_id)

    def test_repository_manifest_is_valid(self) -> None:
        items, utilities, exceptions = self.validate()
        self.assertEqual(items, 19)
        self.assertEqual(utilities, 4)
        self.assertGreaterEqual(exceptions, 15)

    def test_expired_exception_fails(self) -> None:
        self.find_exception(self.exceptions, "ui.shared.app-update")["review_by"] = "2026-01-01"
        with self.assertRaisesRegex(MODULE.ValidationError, "review_by is expired"):
            self.validate()

    def test_exception_review_window_over_180_days_fails(self) -> None:
        self.find_exception(self.exceptions, "ui.shared.app-update")["review_by"] = "2099-01-01"
        with self.assertRaisesRegex(MODULE.ValidationError, "within 180 days"):
            self.validate()

    def test_platform_system_requires_exception(self) -> None:
        self.find_item(self.manifest, "platform.shared.app-update")["exception_id"] = "ui.missing"
        with self.assertRaisesRegex(MODULE.ValidationError, "unknown exception_id"):
            self.validate()

    def test_not_applicable_cannot_have_exception(self) -> None:
        self.find_item(self.manifest, "platform.windows.github")["exception_id"] = "ui.shared.app-update"
        with self.assertRaisesRegex(MODULE.ValidationError, "non-exception item cannot have exception_id"):
            self.validate()

    def test_missing_marker_fails(self) -> None:
        item = self.find_item(self.manifest, "platform.shared.app-update")
        item["surfaces"][0]["marker"] = "marker-that-does-not-exist"
        with self.assertRaisesRegex(MODULE.ValidationError, "marker not found"):
            self.validate()

    def test_ui_exception_with_business_marker_fails(self) -> None:
        exception = self.find_exception(self.exceptions, "ui.shared.app-update")
        exception["surface"] = "Sources/KshiftUI/AppModel.swift"
        with self.assertRaisesRegex(MODULE.ValidationError, "forbidden markers"):
            self.validate()

    def test_adapter_utility_cannot_be_product_surface(self) -> None:
        self.manifest["adapter_utilities"][0]["product_surface"] = True
        with self.assertRaisesRegex(MODULE.ValidationError, "product_surface must be false"):
            self.validate()

    def test_required_item_missing_fails(self) -> None:
        self.manifest["items"] = [
            item for item in self.manifest["items"]
            if item["id"] != "platform.shared.interactive-auth"
        ]
        with self.assertRaisesRegex(MODULE.ValidationError, "required platform items missing"):
            self.validate()

    def test_debug_harness_cannot_be_product_surface(self) -> None:
        item = self.find_item(self.manifest, "platform.shared.app-update")
        exception = self.find_exception(self.exceptions, "ui.shared.app-update")
        item["ui_surface"] = "Apps/KshiftMacOS/MacReleaseEvidence.swift"
        exception["surface"] = "Apps/KshiftMacOS/MacReleaseEvidence.swift"
        with self.assertRaisesRegex(MODULE.ValidationError, "cannot be product surface"):
            self.validate()

    def test_future_capability_requires_target(self) -> None:
        item = self.find_item(self.manifest, "platform.shared.interactive-auth")
        del item["target"]
        with self.assertRaisesRegex(MODULE.ValidationError, "target required"):
            self.validate()


if __name__ == "__main__":
    unittest.main()
