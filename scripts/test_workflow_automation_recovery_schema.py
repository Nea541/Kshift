#!/usr/bin/env python3
"""Contract tests for Workflow Automation recovery observations and tombstones."""

import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "schemas/workflow-automation-recovery.v1.schema.json"
PENDING = ROOT / "schemas/examples/workflow-automation-recovery-pending.v1.example.json"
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
    def test_recover_is_idempotent_write_with_stable_contract(self):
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
                "replay_guard": "same_automation_principal_exact_command_and_recovery_observation_or_terminal_outcome",
            },
        )
        self.assertIn("observation", recover["output_schema"]["properties"])
        self.assertEqual(len(recover["output_schema"]["allOf"]), 3)

        contract = CONTRACT.read_text(encoding="utf-8")
        runbook = RUNBOOK.read_text(encoding="utf-8")
        proto = PROTO.read_text(encoding="utf-8")
        protocol = PROTOCOL.read_text(encoding="utf-8")
        integration = INTEGRATION.read_text(encoding="utf-8")
        for error in (
            "automation_command_collision",
            "automation_command_closed_uncommitted",
            "automation_recovery_observation_pending",
            "automation_recovery_not_expired",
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
        self.assertIn("machine-to-machine", integration)
        self.assertIn("message WorkflowAutomationAttribution", proto)
        self.assertIn("message WorkflowAutomationRecoveryObservation", proto)
        self.assertNotIn("message WorkflowAutomationEventProjection", proto)
        self.assertIn("WorkflowAuthorizationBasis authorization_basis = 15", proto)
        self.assertIn("WorkflowAutomationAttribution automation = 16", proto)
        self.assertIn("WorkflowAuthorizationBasis authorization_basis = 7", proto)
        self.assertIn("WorkflowAutomationAttribution automation = 8", proto)
        self.assertIn("WorkflowAutomationRecoveryObservation observation = 7", proto)

    def test_examples_and_recovery_conditions(self):
        pending = json.loads(PENDING.read_text(encoding="utf-8"))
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
                [*AJV, "-d", str(PENDING), "-d", str(COMMITTED), "-d", str(CLOSED)],
                cwd=ROOT, capture_output=True, text=True, check=False,
            )
            self.assertEqual(accepted.returncode, 0, accepted.stdout + accepted.stderr)

            automation_record = copy.deepcopy(committed["record"])
            automation_record["actor"] = {"actor_id": "human-should-not-appear"}

            invalid = [
                case("invalid-unspecified-state", closed, ("recovery_state",), 0),
                case("invalid-pending-receipt", pending, ("receipt",), committed["receipt"]),
                case("invalid-pending-state", pending, ("state",), committed["state"]),
                case("invalid-pending-record", pending, ("record",), committed["record"]),
                case("invalid-pending-writeback", pending, ("writeback",), committed["writeback"]),
                case("invalid-pending-tombstone", pending,
                     ("closed_uncommitted",), closed["closed_uncommitted"]),
                case("invalid-committed-no-receipt", committed, ("receipt",), None),
                case("invalid-committed-with-tombstone", committed,
                     ("closed_uncommitted",), closed["closed_uncommitted"]),
                case("invalid-committed-with-observation", committed,
                     ("observation",), pending["observation"]),
                case("invalid-closed-with-receipt", closed, ("receipt",), committed["receipt"]),
                case("invalid-closed-with-state", closed, ("state",), committed["state"]),
                case("invalid-closed-with-record", closed, ("record",), committed["record"]),
                case("invalid-closed-with-writeback", closed,
                     ("writeback",), committed["writeback"]),
                case("invalid-closed-missing-tombstone", closed, ("closed_uncommitted",), None),
                case("invalid-closed-missing-observation", closed, ("observation",), None),
                case("invalid-role-unspecified", committed,
                     ("receipt", "automation", "workflow_role"), 0),
                case("invalid-role-unknown", closed,
                     ("closed_uncommitted", "automation", "workflow_role"), 99),
                case("invalid-human-basis", closed, ("closed_uncommitted", "authorization_basis"), 1),
                case("invalid-pending-observation-state", pending, ("observation", "state"), 2),
                case("invalid-closed-observation-state", closed, ("observation", "state"), 1),
                case("invalid-automation-record-actor", committed, ("record",), automation_record),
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

        self.assertEqual(pending["observation"]["first_seen_at_unix_seconds"], 1790000000)
        self.assertEqual(pending["observation"]["expires_at_unix_seconds"], 1790000120)
        self.assertEqual(closed["recovery_state"], 3)
        self.assertEqual(closed["closed_uncommitted"]["terminal_id"],
                         json.loads(CLOSED.read_text(encoding="utf-8"))["closed_uncommitted"]["terminal_id"])

    def test_observation_ttl_replay_and_late_commands_fail_closed(self):
        pending_base = json.loads(PENDING.read_text(encoding="utf-8"))
        closed_base = json.loads(CLOSED.read_text(encoding="utf-8"))
        command_key = ("project", "workflow", "client", "command")
        observations = {}
        tombstones = {}

        def recover(key, now, ttl=120):
            if key in tombstones:
                return tombstones[key]
            if key in observations:
                observation = observations[key]
                if now < observation["expires_at_unix_seconds"]:
                    return pending_response(observation)
                tombstone = copy.deepcopy(closed_base)
                tombstone["observation"] = copy.deepcopy(observation)
                tombstone["observation"]["state"] = 2
                tombstone["closed_uncommitted"]["observation_id"] = observation["observation_id"]
                observation["state"] = 2
                tombstones[key] = tombstone
                return tombstone
            observation = copy.deepcopy(pending_base["observation"])
            observation["first_seen_at_unix_seconds"] = now
            observation["expires_at_unix_seconds"] = now + ttl
            observations[key] = observation
            return pending_response(observation)

        def pending_response(observation):
            response = copy.deepcopy(pending_base)
            response["observation"] = copy.deepcopy(observation)
            return response

        def prepare_or_execute(key):
            if key in tombstones:
                return "automation_command_closed_uncommitted"
            if key in observations:
                return "automation_recovery_observation_pending"
            return "allowed"

        first = recover(command_key, 100)
        retry = recover(command_key, 101)
        self.assertEqual(first, retry)
        self.assertEqual(len(observations), 1)
        self.assertEqual(first["observation"]["first_seen_at_unix_seconds"], 100)
        self.assertEqual(first["observation"]["expires_at_unix_seconds"], 220)
        self.assertEqual(prepare_or_execute(command_key),
                         "automation_recovery_observation_pending")

        before_expiry = recover(command_key, 219)
        self.assertEqual(before_expiry, retry)
        self.assertEqual(recover(command_key, 220)["recovery_state"], 3)
        first_closed = recover(command_key, 221)
        second_closed = recover(command_key, 999)
        self.assertIs(first_closed, second_closed)
        self.assertEqual(first_closed["closed_uncommitted"]["terminal_id"],
                         second_closed["closed_uncommitted"]["terminal_id"])
        self.assertEqual(len(tombstones), 1)
        self.assertEqual(prepare_or_execute(command_key),
                         "automation_command_closed_uncommitted")


if __name__ == "__main__":
    unittest.main()
