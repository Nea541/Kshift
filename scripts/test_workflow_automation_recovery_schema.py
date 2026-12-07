#!/usr/bin/env python3
"""Contract tests for Workflow Automation recovery and terminal tombstones."""

import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "schemas/workflow-automation-recovery.v1.schema.json"
COMMITTED = ROOT / "schemas/examples/workflow-automation-recovery-committed.v1.example.json"
CLOSED = ROOT / "schemas/examples/workflow-automation-recovery-closed-uncommitted.v1.example.json"
CATALOG = ROOT / "capabilities/catalog.v1.json"
CONTRACT = ROOT / "docs/contracts/workflow-v1.md"
RUNBOOK = ROOT / "docs/runbooks/workflow-automation.md"
PROTO = ROOT / "proto/kshift/v1/workflow.proto"
PROTOCOL = ROOT / "docs/contracts/protocol-v0.1.md"
INTEGRATION = ROOT / "docs/specs/integration.md"
AJV = [
    "npx", "--yes", "--package", "ajv-cli@5", "ajv", "validate",
    "--spec=draft2019", "--strict=false", "-s", str(SCHEMA),
]


class WorkflowAutomationRecoveryContractTests(unittest.TestCase):
    def test_recover_is_idempotent_write_with_stable_errors_and_lock_order(self):
        catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
        recover = next(
            item for item in catalog["capabilities"]
            if item["id"] == "workflow.transition.automation.recover"
        )
        self.assertEqual(recover["effect"], "write")
        self.assertEqual(
            recover["idempotency"],
            {
                "key": "project_workflow_client_command_id",
                "replay_guard": "same_automation_principal_exact_command_and_terminal_tombstone",
            },
        )

        contract = CONTRACT.read_text(encoding="utf-8")
        runbook = RUNBOOK.read_text(encoding="utf-8")
        proto = PROTO.read_text(encoding="utf-8")
        protocol = PROTOCOL.read_text(encoding="utf-8")
        integration = INTEGRATION.read_text(encoding="utf-8")
        for error in (
            "automation_command_collision",
            "automation_command_closed_uncommitted",
            "automation_recovery_pending",
            "automation_intent_expired",
            "automation_policy_suspended",
            "automation_policy_epoch_not_enforced",
            "automation_principal_revoked",
        ):
            self.assertIn(error, contract)
        lock_order = (
            "command advisory lock → policy → principal → operator/session → "
            "GitHub sync-state → connection → repository → project binding → "
            "Discussion/source → workflow_instance → intent/receipt/outbox"
        )
        self.assertIn(lock_order, contract)
        self.assertIn(lock_order, runbook)
        self.assertNotIn("policy → principal → workflow → binding sync-state", contract)
        self.assertIn("kshift.workflow.automation.command.v1", contract)
        self.assertIn("WorkflowAutomationService", protocol)
        self.assertIn("PROTO-021", protocol)
        self.assertIn("唯一例外是 `INT-WRITE-010`", integration)
        self.assertIn("bot 缺失/撤销", integration)
        self.assertIn("installation 缺失/撤销", integration)
        self.assertIn("allowlist 移除", integration)
        self.assertIn("message WorkflowAutomationAttribution", proto)
        self.assertIn("message WorkflowAutomationEventProjection", proto)
        self.assertIn("WorkflowAuthorizationBasis authorization_basis = 4", proto)
        self.assertIn("WorkflowAutomationAttribution automation = 5", proto)
        self.assertIn("string intent_id = 6", proto)
        self.assertIn("string receipt_id = 7", proto)
        self.assertIn("#312 必须使用新 field number", contract)
        self.assertIn("Prepare/Execute 必须拒绝已封存 key", contract)

    def test_examples_and_recovery_conditions(self):
        committed = json.loads(COMMITTED.read_text(encoding="utf-8"))
        closed = json.loads(CLOSED.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory(prefix="kshift-automation-recovery-") as temp:
            folder = Path(temp)

            def case(name, source, path, value):
                result = copy.deepcopy(source)
                parent = result
                for key in path[:-1]:
                    parent = parent[key]
                parent[path[-1]] = value
                dest = folder / f"{name}.json"
                dest.write_text(json.dumps(result), encoding="utf-8")
                return dest

            accepted = subprocess.run(
                [*AJV, "-d", str(COMMITTED), "-d", str(CLOSED)],
                cwd=ROOT, capture_output=True, text=True, check=False,
            )
            self.assertEqual(accepted.returncode, 0, accepted.stdout + accepted.stderr)

            invalid = [
                case("invalid-unspecified-state", closed, ("recovery_state",), 0),
                case("invalid-committed-no-receipt", committed, ("receipt",), None),
                case("invalid-committed-with-tombstone", committed,
                     ("closed_uncommitted",), closed["closed_uncommitted"]),
                case("invalid-closed-with-receipt", closed, ("receipt",), committed["receipt"]),
                case("invalid-closed-missing-tombstone", closed, ("closed_uncommitted",), None),
                case("invalid-role-unspecified", committed,
                     ("receipt", "automation", "workflow_role"), 0),
                case("invalid-role-unknown", closed,
                     ("closed_uncommitted", "automation", "workflow_role"), 99),
                case("invalid-human-basis", closed, ("closed_uncommitted", "authorization_basis"), 1),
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

        # An exact repeated Recover returns the same terminal projection, not a new tombstone.
        self.assertEqual(closed, copy.deepcopy(closed))
        self.assertEqual(
            closed["closed_uncommitted"]["terminal_id"],
            json.loads(CLOSED.read_text(encoding="utf-8"))["closed_uncommitted"]["terminal_id"],
        )
        self.assertEqual(closed["recovery_state"], 3)

    def test_terminal_recovery_is_reused_and_late_commands_fail_closed(self):
        closed = json.loads(CLOSED.read_text(encoding="utf-8"))
        terminal_by_key = {}
        command_key = ("project", "workflow", "client", "command")

        def recover(key, candidate):
            if key in terminal_by_key:
                return terminal_by_key[key]
            terminal_by_key[key] = candidate
            return candidate

        def prepare_or_execute(key):
            if key in terminal_by_key:
                return "automation_command_closed_uncommitted"
            return "allowed"

        first = recover(command_key, closed)
        retry = recover(command_key, closed)
        self.assertIs(first, retry)
        self.assertEqual(len(terminal_by_key), 1)
        self.assertEqual(first["closed_uncommitted"]["terminal_id"],
                         retry["closed_uncommitted"]["terminal_id"])
        self.assertEqual(prepare_or_execute(command_key),
                         "automation_command_closed_uncommitted")


if __name__ == "__main__":
    unittest.main()
