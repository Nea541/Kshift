#!/usr/bin/env python3
"""Validate the non-interactive Workflow Automation command envelope."""

import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "schemas/workflow-automation-command.v1.schema.json"
EXAMPLE = ROOT / "schemas/examples/workflow-automation-command.v1.example.json"
AJV = [
    "npx", "--yes", "--package", "ajv-cli@5", "ajv", "validate",
    "--spec=draft2019", "--strict=false", "-s", str(SCHEMA),
]


class WorkflowAutomationCommandSchemaTests(unittest.TestCase):
    def test_example_and_negative_authority_matrix(self):
        example = json.loads(EXAMPLE.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory(prefix="kshift-automation-command-") as temp:
            folder = Path(temp)

            def case(name, path, value):
                command = copy.deepcopy(example)
                parent = command
                for key in path[:-1]:
                    parent = parent[key]
                parent[path[-1]] = value
                dest = folder / f"{name}.json"
                dest.write_text(json.dumps(command), encoding="utf-8")
                return dest

            accepted = subprocess.run(
                [*AJV, "-d", str(EXAMPLE)],
                cwd=ROOT, capture_output=True, text=True, check=False,
            )
            self.assertEqual(accepted.returncode, 0, accepted.stdout + accepted.stderr)

            invalid = [
                case("invalid-actor", ("command", "actor"), "claimed-human"),
                case("invalid-role", ("command", "role"), 2),
                case("invalid-confirmed", ("command", "confirmed"), True),
                case("invalid-policy-mode", ("command", "policy_mode"), "enforce"),
                case("invalid-effect", ("command", "effect"), "publish"),
                case("invalid-revision", ("command", "expected_revision"), "1"),
                case("invalid-stage", ("command", "source", "stage"), 2),
                case("invalid-attempt", ("command", "source", "attempt"), "2"),
                case("invalid-action", ("command", "action"), 2),
                case("invalid-rollback", ("command", "rollback_target"), 1),
                case("invalid-policy-epoch", ("command", "expected_policy_epoch"), 0),
                case("invalid-ttl-low", ("command", "intent_ttl_seconds"), 0),
                case("invalid-ttl-high", ("command", "intent_ttl_seconds"), 301),
                case("invalid-empty-version", ("command", "expected_source_version"), ""),
                case("invalid-nil-intent", ("command", "intent_id"),
                     "00000000-0000-0000-0000-000000000000"),
                case("invalid-schema-version", ("schema_version",), 2),
            ]
            rejected = subprocess.run(
                [*AJV, "-d", str(folder / "invalid-*.json")],
                cwd=ROOT, capture_output=True, text=True, check=False,
            )
            result = rejected.stdout + rejected.stderr
            self.assertEqual(rejected.returncode, 1, result)
            for path in invalid:
                with self.subTest(path=path.name):
                    self.assertIn(f"{path} invalid", result)


if __name__ == "__main__":
    unittest.main()
