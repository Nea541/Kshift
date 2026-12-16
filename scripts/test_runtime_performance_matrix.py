import hashlib
import json
import tempfile
import unittest
from pathlib import Path

import runtime_capability_matrix as matrix


class RuntimePerformanceMatrixTests(unittest.TestCase):
    def _write_overrides(self, directory: str, payload: dict) -> Path:
        path = Path(directory) / "overrides.json"
        path.write_text(json.dumps(payload), encoding="utf-8")
        return path

    def test_committed_matrix_covers_every_catalog_capability(self):
        result = matrix.build_matrix(matrix.CATALOG_PATH, matrix.OVERRIDES_PATH)
        catalog_bytes = matrix.CATALOG_PATH.read_bytes()
        catalog = json.loads(catalog_bytes)
        expected_ids = [item["id"] for item in catalog["capabilities"]]
        actual_ids = [row["capability_id"] for row in result["capabilities"]]
        self.assertEqual(result["capability_count"], matrix.EXPECTED_COUNT)
        self.assertEqual(actual_ids, expected_ids)
        self.assertEqual(result["external_bound_count"], 23)
        self.assertEqual(
            result["classification_counts"],
            {
                "capability_achieved": 0,
                "missed": 4,
                "narrow_path_achieved": 5,
                "not_measured": 60,
            },
        )
        self.assertEqual(
            result["measurement_state_counts"],
            {
                "baseline_only": 3,
                "before_after_measured": 9,
                "unmeasured": 57,
            },
        )
        self.assertEqual(result["raw_measurement_count"], 18)
        self.assertEqual(result["catalog_rpc_count"], 50)
        self.assertEqual(result["baseline_observation_count"], 7)
        self.assertEqual(result["narrow_observation_count"], 6)
        self.assertEqual(
            result["catalog_sha256"], hashlib.sha256(catalog_bytes).hexdigest()
        )
        matrix.validate_existing(result, matrix.OUTPUT_DIR)

    def test_every_measurement_has_raw_comparable_p50_and_p95(self):
        result = matrix.build_matrix(matrix.CATALOG_PATH, matrix.OVERRIDES_PATH)
        measured_rows = [row for row in result["capabilities"] if row["measurements"]]
        self.assertEqual(len(measured_rows), 9)
        for row in measured_rows:
            self.assertTrue(row["measurements"])
            for measurement in row["measurements"]:
                self.assertGreater(measurement["baseline"]["p50_ns"], 0)
                self.assertGreater(measurement["baseline"]["p95_ns"], 0)
                self.assertGreater(measurement["after"]["p50_ns"], 0)
                self.assertGreater(measurement["after"]["p95_ns"], 0)
                for field in matrix.COMPARABILITY_FIELDS:
                    self.assertEqual(
                        measurement["baseline"][field],
                        measurement["after"][field],
                    )
                self.assertTrue(measurement["correctness_passed"])
                self.assertTrue(measurement["evidence"])

    def test_work_item_search_records_worklist_matrix_narrow_paths(self):
        result = matrix.build_matrix(matrix.CATALOG_PATH, matrix.OVERRIDES_PATH)
        rows = {row["capability_id"]: row for row in result["capabilities"]}
        row = rows["work_item.search"]
        self.assertEqual(row["classification"], "narrow_path_achieved")
        self.assertEqual(row["measurement_state"], "before_after_measured")
        self.assertEqual(len(row["measurements"]), 9)
        self.assertTrue(
            all(measurement["scope_class"] == "narrow_path" for measurement in row["measurements"])
        )
        self.assertTrue(all(measurement["gate_eligible"] for measurement in row["measurements"]))
        self.assertTrue(
            all(measurement["correctness_passed"] for measurement in row["measurements"])
        )
        self.assertTrue(
            all(
                measurement["p50_speedup"] >= 1000
                and measurement["p95_speedup"] >= 1000
                for measurement in row["measurements"]
            )
        )
        self.assertTrue(
            all(
                "WorkListSession cached" in measurement["scope"]
                and "not a capability-level claim" in measurement["note"]
                for measurement in row["measurements"]
            )
        )
        self.assertNotEqual(row["classification"], "capability_achieved")
        self.assertEqual(result["classification_counts"]["capability_achieved"], 0)

    def test_runtime_index_evidence_is_attached_to_task_search(self):
        result = matrix.build_matrix(matrix.CATALOG_PATH, matrix.OVERRIDES_PATH)
        rows = {row["capability_id"]: row for row in result["capabilities"]}
        runtime_ids = {
            measurement["id"]
            for measurement in rows["task.search"]["measurements"]
        }
        self.assertEqual(
            runtime_ids,
            {"runtime-index-people-schedule-warm", "runtime-index-calendar-warm"},
        )
        self.assertEqual(
            {measurement["id"] for measurement in rows["project.snapshot"]["measurements"]},
            {"snapshot-client-cache-canonical-json-warm"},
        )
        self.assertEqual(rows["project.snapshot"]["classification"], "narrow_path_achieved")
        self.assertTrue(
            all(
                not path.startswith(matrix.RUNTIME_INDEX_EVIDENCE_PREFIX)
                for measurement in rows["project.snapshot"]["measurements"]
                for path in measurement["evidence"]
            )
        )

    def test_post_merge_narrow_measurements_keep_their_scope_and_caveats(self):
        result = matrix.build_matrix(matrix.CATALOG_PATH, matrix.OVERRIDES_PATH)
        rows = {row["capability_id"]: row for row in result["capabilities"]}
        self.assertEqual(rows["project.snapshot"]["classification"], "narrow_path_achieved")
        self.assertIn("FFI-owned-buffer", rows["project.snapshot"]["measurements"][0]["note"])
        for capability_id in ("task.get", "task.history"):
            self.assertEqual(rows[capability_id]["classification"], "narrow_path_achieved")
            self.assertEqual(len(rows[capability_id]["measurements"]), 1)
        self.assertIn("96.41x", rows["task.get"]["measurements"][0]["note"])
        self.assertAlmostEqual(rows["task.get"]["measurements"][0]["p50_speedup"], 215.024707, places=5)
        self.assertAlmostEqual(rows["task.get"]["measurements"][0]["p95_speedup"], 148.100857, places=5)
        self.assertAlmostEqual(rows["task.history"]["measurements"][0]["p50_speedup"], 168.643747, places=5)
        self.assertAlmostEqual(rows["task.history"]["measurements"][0]["p95_speedup"], 134.541636, places=5)
        pipeline = rows["workflow.pipeline.get"]
        self.assertEqual(pipeline["classification"], "missed")
        self.assertAlmostEqual(pipeline["measurements"][0]["p50_speedup"], 74.123938, places=5)
        self.assertAlmostEqual(pipeline["measurements"][0]["p95_speedup"], 61.093417, places=5)
        self.assertIn("gRPC/TLS", pipeline["measurements"][0]["scope"])

    def test_runtime_index_evidence_cannot_be_attached_to_project_snapshot(self):
        overrides = json.loads(matrix.OVERRIDES_PATH.read_text())
        overrides["measurements"]["project.snapshot"] = [overrides["measurements"]["task.search"].pop(0)]
        with tempfile.TemporaryDirectory() as directory:
            override_path = self._write_overrides(directory, overrides)
            with self.assertRaisesRegex(ValueError, "RuntimeIndex evidence belongs to task.search"):
                matrix.build_matrix(matrix.CATALOG_PATH, override_path)

    def test_narrow_path_result_cannot_be_marked_capability_achieved(self):
        overrides = json.loads(matrix.OVERRIDES_PATH.read_text())
        overrides["classifications"]["task.search"] = "capability_achieved"
        with tempfile.TemporaryDirectory() as directory:
            override_path = self._write_overrides(directory, overrides)
            with self.assertRaisesRegex(
                ValueError,
                "capability_achieved requires only catalog_capability measurements",
            ):
                matrix.build_matrix(matrix.CATALOG_PATH, override_path)

    def test_baseline_after_comparability_is_fail_closed(self):
        overrides = json.loads(matrix.OVERRIDES_PATH.read_text())
        overrides["measurements"]["project.overview"][0]["after"]["fixture_id"] = "different-fixture"
        with tempfile.TemporaryDirectory() as directory:
            override_path = self._write_overrides(directory, overrides)
            with self.assertRaisesRegex(ValueError, "baseline/after fixture_id differ"):
                matrix.build_matrix(matrix.CATALOG_PATH, override_path)

    def test_duplicate_capability_is_rejected(self):
        catalog = json.loads(matrix.CATALOG_PATH.read_text())
        catalog["capabilities"][1]["id"] = catalog["capabilities"][0]["id"]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "catalog.json"
            path.write_text(json.dumps(catalog))
            with self.assertRaisesRegex(ValueError, "duplicate capability ids"):
                matrix.build_matrix(path, matrix.OVERRIDES_PATH)

    def test_catalog_count_is_fail_closed(self):
        catalog = json.loads(matrix.CATALOG_PATH.read_text())
        catalog["capabilities"] = catalog["capabilities"][:-1]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "catalog.json"
            path.write_text(json.dumps(catalog))
            with self.assertRaisesRegex(ValueError, "expected 69 capabilities"):
                matrix.build_matrix(path, matrix.OVERRIDES_PATH)


if __name__ == "__main__":
    unittest.main()
