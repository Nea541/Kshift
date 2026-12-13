import json
import tempfile
import unittest
from pathlib import Path

import runtime_capability_matrix as matrix


class RuntimePerformanceMatrixTests(unittest.TestCase):
    def test_committed_matrix_covers_every_catalog_capability(self):
        result = matrix.build_matrix(matrix.CATALOG_PATH, matrix.OVERRIDES_PATH)
        catalog = json.loads(matrix.CATALOG_PATH.read_text())
        expected_ids = [item["id"] for item in catalog["capabilities"]]
        actual_ids = [row["capability_id"] for row in result["capabilities"]]
        self.assertEqual(result["capability_count"], matrix.EXPECTED_COUNT)
        self.assertEqual(actual_ids, expected_ids)
        self.assertTrue(all(row["target"]["factor"] == 100 for row in result["capabilities"]))
        measured = [row for row in result["capabilities"] if row["workload"]["status"] == "measured"]
        not_measured = [row for row in result["capabilities"] if row["workload"]["status"] == "not_measured"]
        self.assertEqual(len(measured), 7)
        self.assertEqual(len(not_measured), 62)
        for row in measured:
            self.assertIsNotNone(row["workload"]["baseline"])
        matrix.validate_existing(result, matrix.OUTPUT_DIR)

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
