#!/usr/bin/env python3
from __future__ import annotations

import copy
import hashlib
import json
import tempfile
import unittest
from pathlib import Path

from navigation_transition_matrix import MatrixError, REQUIRED_ROWS, validate_matrix


class NavigationTransitionMatrixTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        (self.root / "capabilities").mkdir(parents=True)
        (self.root / "evidence").mkdir()
        (self.root / "evidence" / "proof.md").write_text("proof\n")
        self.catalog = {
            "capabilities": [
                {"id": "task.search"},
                {"id": "work_item.search"},
            ]
        }
        catalog_path = self.root / "capabilities" / "catalog.v1.json"
        catalog_path.write_text(json.dumps(self.catalog))
        self.catalog_hash = hashlib.sha256(catalog_path.read_bytes()).hexdigest()

        rows = []
        for row_id in sorted(REQUIRED_ROWS):
            if row_id == "ui.mixed.action_to_layout":
                ownership = "mixed"
                classification = "diagnostic_only"
                baseline = None
                after = None
                gate_metric = False
                speedup = None
            elif row_id == "ui.page_switch.enter_board":
                ownership = "kshift_owned"
                classification = "narrow_path_achieved"
                baseline = self._measurement(2_000, 2_200, "F1000", "E1", "warm")
                after = self._measurement(10, 11, "F1000", "E1", "warm")
                gate_metric = True
                speedup = {"p50": 200.0, "p95": 200.0}
            else:
                ownership = "kshift_owned"
                classification = "not_measured"
                baseline = None
                after = None
                gate_metric = False
                speedup = None
            rows.append(
                {
                    "row_id": row_id,
                    "related_capability_ids": ["task.search"],
                    "ownership": ownership,
                    "metric": "kshift_owned_prepare_ns",
                    "classification": classification,
                    "gate_metric": gate_metric,
                    "fixture_id": "F1000",
                    "environment_id": "E1",
                    "cache_state": "warm" if baseline else "not_measured",
                    "warmup_samples": 5 if baseline else None,
                    "samples": 30 if baseline else None,
                    "baseline": baseline,
                    "after": after,
                    "speedup": speedup,
                    "correctness_passed": True if baseline else None,
                    "cache_build_counters": {"projection_build": 1} if baseline else {},
                    "evidence": ["evidence/proof.md"],
                }
            )
        self.matrix = {
            "schema_version": 1,
            "matrix_kind": "ui_transition",
            "catalog_snapshot_sha256": self.catalog_hash,
            "policy": {
                "owned_gate_factor": 100,
                "owned_samples_min": 30,
                "owned_warmup_min": 5,
                "mixed_metrics_cannot_satisfy_owned_gate": True,
            },
            "fixtures": {"F1000": {"tasks": 1000, "fixture_sha256": "a" * 64}},
            "environment_profiles": {"E1": {"platform": "macOS"}},
            "rows": rows,
        }

    def tearDown(self) -> None:
        self.temp.cleanup()

    def _measurement(self, p50: float, p95: float, fixture: str, environment: str, cache: str):
        return {
            "p50_ns": p50,
            "p95_ns": p95,
            "fixture_id": fixture,
            "environment_id": environment,
            "metric": "kshift_owned_prepare_ns",
            "cache_state": cache,
        }

    def test_valid_matrix_passes(self) -> None:
        result = validate_matrix(self.root, self.matrix)
        self.assertTrue(result["checked"])
        self.assertEqual(result["requirements_count"], len(REQUIRED_ROWS))
        self.assertEqual(result["counts"]["narrow_path_achieved"], 1)

    def test_overclaimed_p95_fails(self) -> None:
        matrix = copy.deepcopy(self.matrix)
        row = next(r for r in matrix["rows"] if r["row_id"] == "ui.page_switch.enter_board")
        row["after"]["p95_ns"] = 50
        row["speedup"]["p95"] = 44.0
        with self.assertRaisesMatrix("p50 and p95"):
            validate_matrix(self.root, matrix)

    def test_mixed_metric_cannot_be_gate(self) -> None:
        matrix = copy.deepcopy(self.matrix)
        row = next(r for r in matrix["rows"] if r["row_id"] == "ui.mixed.action_to_layout")
        row["gate_metric"] = True
        with self.assertRaisesMatrix("diagnostic rows cannot be gate metrics"):
            validate_matrix(self.root, matrix)

    def test_missing_required_row_fails(self) -> None:
        matrix = copy.deepcopy(self.matrix)
        matrix["rows"] = matrix["rows"][1:]
        with self.assertRaisesMatrix("missing required rows"):
            validate_matrix(self.root, matrix)

    def assertRaisesMatrix(self, text: str):
        return _MatrixContext(self, text)


class _MatrixContext:
    def __init__(self, test: NavigationTransitionMatrixTests, text: str) -> None:
        self.test = test
        self.text = text

    def __enter__(self) -> None:
        return None

    def __exit__(self, exc_type, exc, tb) -> bool:
        self.test.assertIsNotNone(exc)
        self.test.assertIsInstance(exc, MatrixError)
        self.test.assertIn(self.text, str(exc))
        return True


if __name__ == "__main__":
    unittest.main()
