#!/usr/bin/env python3
"""Validate the S3 draft examples without enabling any runtime binding."""

import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "schemas/workflow-transition-draft.v1.schema.json"
EXAMPLE = ROOT / "schemas/examples/workflow-transition-draft.v1.example.json"
AJV = [
    "npx", "--yes", "--package", "ajv-cli@5", "ajv", "validate",
    "--spec=draft2019", "--strict=false", "-s", str(SCHEMA),
]


class WorkflowTransitionDraftSchemaTests(unittest.TestCase):
    def test_examples_and_negative_matrix(self):
        example = json.loads(EXAMPLE.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory(prefix="kshift-s3-draft-") as temp:
            folder = Path(temp)

            def case(name, path, value):
                draft = copy.deepcopy(example)
                parent = draft
                for key in path[:-1]:
                    parent = parent[key]
                parent[path[-1]] = value
                dest = folder / f"{name}.json"
                dest.write_text(json.dumps(draft), encoding="utf-8")
                return dest

            pos_precision = case("valid-large-revision", ("transition", "expected_revision"),
                                 "9007199254740993")
            accepted = subprocess.run(
                [*AJV, "-d", str(EXAMPLE), "-d", str(pos_precision)],
                cwd=ROOT, capture_output=True, text=True, check=False,
            )
            self.assertEqual(accepted.returncode, 0, accepted.stdout + accepted.stderr)

            invalid = [
                case("invalid-confirmed", ("confirmed",), True),
                case("invalid-decision", ("decision",), {"allowed": True}),
                case("invalid-challenge", ("transition", "challenge"), "opaque-placeholder"),
                case("invalid-actor", ("selector", "actor"), "claimed-human"),
                case("invalid-session", ("gui_session",), "claimed-session"),
                case("invalid-version", ("schema_version",), 2),
                case("invalid-revision-leading-zero", ("transition", "expected_revision"), "01"),
                case("invalid-revision-number", ("transition", "expected_revision"), 9007199254740993),
                case("invalid-revision-whitespace", ("transition", "expected_revision"), "1\n"),
                case("invalid-attempt-zero", ("transition", "source", "attempt"), "0"),
                case("invalid-unknown-action", ("transition", "action"), 99),
                case("invalid-merge", ("transition", "source", "stage"), 6),
                case("invalid-archive", ("transition", "source", "stage"), 11),
                case("invalid-target-without-rollback", ("transition", "rollback_target"), 2),
                case("invalid-rollback-no-target", ("transition", "action"), 7),
                case("invalid-nil-id", ("transition", "command_id"),
                     "00000000-0000-0000-0000-000000000000"),
                case("invalid-reason-nul", ("transition", "reason"), "note\0"),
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
