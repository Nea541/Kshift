import json
import sys
import tempfile
import unittest
from pathlib import Path

import runtime_benchmark as benchmark


class RuntimeBenchmarkTests(unittest.TestCase):
    def test_percentile_uses_nearest_rank(self):
        self.assertEqual(benchmark.percentile_ns([5, 1, 3, 2, 4], 0.50), 3)
        self.assertEqual(benchmark.percentile_ns([5, 1, 3, 2, 4], 0.95), 5)

    def test_compare_requires_same_invocation_and_proves_100x(self):
        workload = {
            "id": "task.get-local",
            "capability_id": "task.get",
            "surface": "ffi",
            "command": ["fixture"],
            "cwd": ".",
            "env": {},
            "samples": 30,
        }
        digest = benchmark.invocation_digest(workload)

        def row(p50, p95):
            return {
                "workload_id": workload["id"],
                "capability_id": workload["capability_id"],
                "surface": workload["surface"],
                "metric": "self_owned_wall_clock",
                "samples": 30,
                "failure_count": 0,
                "p50_ns": p50,
                "p95_ns": p95,
                "min_ns": p50,
                "max_ns": p95,
                "mean_ns": p50,
                "throughput_per_second": 1,
                "correctness_passed": True,
                "invocation_digest": digest,
                "failures": [],
            }

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            base = {
                "suite_id": "suite",
                "machine": {"machine": "arm64"},
                "workloads": [row(100_000_000, 150_000_000)],
            }
            after = {
                "suite_id": "suite",
                "machine": {"machine": "arm64"},
                "workloads": [row(1_000_000, 1_500_000)],
            }
            baseline_path = root / "baseline.json"
            after_path = root / "after.json"
            output = root / "comparison.json"
            baseline_path.write_text(json.dumps(base))
            after_path.write_text(json.dumps(after))
            benchmark.compare_results(baseline_path, after_path, output)
            comparison = json.loads(output.read_text())
            self.assertEqual(comparison["comparisons"][0]["status"], "achieved")
            self.assertEqual(comparison["comparisons"][0]["p50_speedup"], 100)
            self.assertEqual(comparison["comparisons"][0]["p95_speedup"], 100)

    def test_runner_records_real_samples(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            plan = {
                "schema_version": 1,
                "suite_id": "runner-self-test",
                "workloads": [
                    {
                        "id": "noop",
                        "capability_id": "project.list",
                        "surface": "cli",
                        "command": [sys.executable, "-c", "import time; time.sleep(0.001)"],
                        "samples": 3,
                        "warmup_samples": 1,
                        "timeout_seconds": 5,
                    }
                ],
            }
            plan_path = root / "plan.json"
            output = root / "result.json"
            plan_path.write_text(json.dumps(plan))
            benchmark.run_plan(plan_path, output, Path.cwd())
            result = json.loads(output.read_text())
            row = result["workloads"][0]
            self.assertEqual(row["samples"], 3)
            self.assertTrue(row["correctness_passed"])
            self.assertGreater(row["p50_ns"], 0)


if __name__ == "__main__":
    unittest.main()
