#!/usr/bin/env python3
"""Local, auditable bridge from `gh webhook forward` to Kshift's App webhook route.

GitHub repository webhooks created by `gh webhook forward` do not include the
GitHub App `installation` object required by Kshift. This bridge verifies the
forwarder HMAC, validates the repository identity, injects only the already
verified App installation identity, re-signs the otherwise unchanged payload
for Kshift, and records both digests. It never changes repository facts.
"""

from __future__ import annotations

import argparse
import hashlib
import hmac
import http.client
import json
import os
import ssl
import sys
import tempfile
import threading
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import urlparse
from urllib.request import Request, urlopen


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def read_secret(path: Path) -> bytes:
    value = path.read_bytes().strip()
    if not value:
        raise ValueError(f"secret file is empty: {path}")
    return value


def signature(secret: bytes, body: bytes) -> str:
    return "sha256=" + hmac.new(secret, body, hashlib.sha256).hexdigest()


def verify(secret: bytes, body: bytes, header: str | None) -> bool:
    if not header:
        return False
    expected = signature(secret, body)
    return hmac.compare_digest(expected, header.strip())


class BridgeState:
    def __init__(self, args: argparse.Namespace) -> None:
        self.forward_secret = read_secret(args.forward_secret_file)
        self.kshift_secret = read_secret(args.kshift_secret_file)
        self.installation_id = args.installation_id
        self.installation_source = args.installation_source
        self.repository_id = args.repository_id
        self.connection_id = args.connection_id
        self.run_id = args.run_id
        self.target = urlparse(args.target_url)
        self.ca_file = args.ca_file
        self.audit_file = args.audit_file
        self.events_dir = args.events_dir
        self.lock = threading.Lock()
        self.armed: dict[str, Any] | None = None
        self.events_dir.mkdir(parents=True, exist_ok=True)
        self.audit_file.parent.mkdir(parents=True, exist_ok=True)

    def append_audit(self, row: dict[str, Any]) -> None:
        with self.lock:
            with self.audit_file.open("a", encoding="utf-8") as handle:
                handle.write(json.dumps(row, sort_keys=True, separators=(",", ":")))
                handle.write("\n")

    def forward(self, body: bytes, headers: dict[str, str]) -> dict[str, Any]:
        parsed = json.loads(body)
        payload_repository = parsed.get("repository", {}).get("id")
        if payload_repository != self.repository_id:
            raise ValueError(
                f"repository identity mismatch: expected {self.repository_id}, got {payload_repository}"
            )
        if "installation" not in parsed:
            parsed["installation"] = {"id": self.installation_id}
        elif parsed["installation"].get("id") != self.installation_id:
            raise ValueError("payload installation does not match the verified installation")
        normalized = json.dumps(parsed, sort_keys=True, separators=(",", ":")).encode()
        signed = signature(self.kshift_secret, normalized)
        target_path = f"/webhooks/github/{self.connection_id}"
        context = ssl.create_default_context(cafile=self.ca_file)
        connection_class = (
            http.client.HTTPSConnection
            if self.target.scheme == "https"
            else http.client.HTTPConnection
        )
        kwargs = {"context": context} if connection_class is http.client.HTTPSConnection else {}
        connection = connection_class(self.target.hostname, self.target.port, timeout=30, **kwargs)
        connection.request(
            "POST",
            target_path,
            body=normalized,
            headers={
                "Content-Type": "application/json",
                "X-GitHub-Delivery": headers["x-github-delivery"],
                "X-GitHub-Event": headers["x-github-event"],
                "X-GitHub-Hook-Installation-Target-Type": headers[
                    "x-github-hook-installation-target-type"
                ],
                "X-GitHub-Hook-Installation-Target-Id": headers[
                    "x-github-hook-installation-target-id"
                ],
                "X-Hub-Signature-256": signed,
                "User-Agent": "Kshift-Acceptance-334-Webhook-Bridge/1",
            },
        )
        response = connection.getresponse()
        response_body = response.read().decode("utf-8", errors="replace")
        connection.close()
        if response.status not in (202, 409):
            raise RuntimeError(f"Kshift webhook returned {response.status}: {response_body[:1000]}")
        return {
            "status": response.status,
            "response": response_body[:4000],
            "normalized_sha256": hashlib.sha256(normalized).hexdigest(),
            "signature": signed,
        }


class Handler(BaseHTTPRequestHandler):
    server: "BridgeServer"

    def _json(self, status: int, value: dict[str, Any]) -> None:
        body = json.dumps(value, sort_keys=True).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        if self.path == "/health":
            self._json(200, {
                "ok": True,
                "run_id": self.server.state.run_id,
                "installation_identity_source": self.server.state.installation_source,
                "time": utc_now(),
            })
            return
        self._json(404, {"error": "not found"})

    def do_POST(self) -> None:
        if self.path == "/control":
            self._control()
            return
        if self.path != "/hooks":
            self._json(404, {"error": "not found"})
            return
        self._hook()

    def _control(self) -> None:
        length = int(self.headers.get("content-length", "0"))
        command = json.loads(self.rfile.read(length) or b"{}")
        with self.server.state.lock:
            if isinstance(command.get("arm"), dict):
                arm = dict(command["arm"])
                required = {"scenario", "delivery_id", "event", "issue_number", "action"}
                if not required.issubset(arm):
                    self._json(400, {"error": "arm requires scenario, delivery_id, event, issue_number and action"})
                    return
                self.server.state.armed = arm
            snapshot = {
                "armed": self.server.state.armed,
            }
        self._json(200, snapshot)

    def _hook(self) -> None:
        length = int(self.headers.get("content-length", "0"))
        body = self.rfile.read(length)
        lower = {key.lower(): value for key, value in self.headers.items()}
        delivery = lower.get("x-github-delivery", "")
        if not delivery:
            self._json(400, {"error": "missing delivery id"})
            return
        if not verify(
            self.server.state.forward_secret,
            body,
            lower.get("x-hub-signature-256"),
        ):
            self._json(401, {"error": "invalid forwarder signature"})
            return
        parsed = json.loads(body)
        if parsed.get("repository", {}).get("id") != self.server.state.repository_id:
            self._json(400, {"error": "repository identity mismatch"})
            return

        event_name = lower.get("x-github-event", "")
        issue = parsed.get("issue") or {}
        pull = parsed.get("pull_request") or {}
        discussion = parsed.get("discussion") or {}
        review = parsed.get("review") or {}
        check = parsed.get("check_run") or {}
        check_pulls = check.get("pull_requests") or []
        event_object = issue or pull or discussion or review or check
        source_object = (
            parsed.get("comment")
            if event_name == "issue_comment"
            else review
            if event_name == "pull_request_review"
            else event_object
        ) or {}
        event_issue_number = (
            issue.get("number")
            or pull.get("number")
            or discussion.get("number")
            or (check_pulls[0].get("number") if check_pulls else None)
        )
        source_version = (
            source_object.get("updated_at")
            or source_object.get("updatedAt")
            or source_object.get("submitted_at")
            or source_object.get("completed_at")
            or source_object.get("started_at")
            or source_object.get("created_at")
        )
        drop = False
        hold = False
        armed = None
        with self.server.state.lock:
            candidate = self.server.state.armed
            matches = bool(
                candidate
                and candidate.get("event") == event_name
                and (candidate.get("issue_number") is None or str(candidate.get("issue_number")) == str(event_issue_number))
                and (candidate.get("action") is None or candidate.get("action") == parsed.get("action"))
                and (candidate.get("source_version") is None or candidate.get("source_version") == source_version)
                and (candidate.get("marker") is None or str(candidate.get("marker")).encode() in body)
            )
            if matches:
                armed = candidate
                self.server.state.armed = None
                delivery = str(candidate["delivery_id"])
                drop = bool(candidate.get("drop"))
                hold = bool(candidate.get("hold"))
        if not matches:
            if event_name == "ping":
                self.server.state.append_audit({
                    "run_id": self.server.state.run_id,
                    "at": utc_now(),
                    "delivery_id": delivery,
                    "event": event_name,
                    "action": parsed.get("action"),
                    "disposition": "ignored_ping",
                    "forwarder_signature_valid": True,
                })
                self._json(204, {})
                return
            self.server.state.append_audit({
                "run_id": self.server.state.run_id,
                "at": utc_now(),
                "delivery_id": delivery,
                "event": event_name,
                "action": parsed.get("action"),
                "issue_number": event_issue_number,
                "source_version": source_version,
                "disposition": "rejected_unmatched_delivery",
                "forwarder_signature_valid": True,
                "installation_identity_source": self.server.state.installation_source,
            })
            self._json(409, {"error": "delivery does not match the armed expectation"})
            return

        captured = self.server.state.events_dir / f"{delivery}.json"
        captured.write_text(
            json.dumps(
                {
                    "run_id": self.server.state.run_id,
                    "delivery_id": delivery,
                    "event": event_name,
                    "headers": lower,
                    "body": parsed,
                    "body_base64": __import__("base64").b64encode(body).decode(),
                    "captured_at": utc_now(),
                },
                indent=2,
                sort_keys=True,
            ),
            encoding="utf-8",
        )
        row: dict[str, Any] = {
            "run_id": self.server.state.run_id,
            "at": utc_now(),
            "delivery_id": delivery,
            "original_delivery_id": lower.get("x-github-delivery"),
            "event": event_name,
            "action": parsed.get("action"),
            "received_sha256": hashlib.sha256(body).hexdigest(),
            "forwarder_signature_valid": True,
            "repository_id": parsed.get("repository", {}).get("id"),
            "incoming_installation_id": (parsed.get("installation") or {}).get("id"),
            "installation_id": None if drop or hold else self.server.state.installation_id,
            "effective_installation_id": None if drop or hold else self.server.state.installation_id,
            "source_version": source_version,
            "injected_installation": "installation" not in parsed,
            "disposition": "forwarded",
            "scenario": armed.get("scenario"),
            "issue_number": event_issue_number,
            "installation_identity_source": self.server.state.installation_source,
        }
        if drop:
            row["disposition"] = "dropped_for_reconcile_test"
            self.server.state.append_audit(row)
            self._json(204, {})
            return
        if hold:
            row["disposition"] = "held_for_ordering_test"
            self.server.state.append_audit(row)
            self._json(204, {})
            return
        try:
            forward_headers = dict(lower)
            forward_headers["x-github-delivery"] = delivery
            forwarded = self.server.state.forward(body, forward_headers)
            row.update(forwarded)
        except Exception as error:  # noqa: BLE001 - evidence must retain the failure
            row["disposition"] = "forward_failed"
            row["error"] = str(error)
            self.server.state.append_audit(row)
            self._json(502, {"error": str(error)})
            return
        row["disposition"] = "accepted_by_kshift"
        self.server.state.append_audit(row)
        self._json(204, {})

    def log_message(self, fmt: str, *args: object) -> None:
        sys.stderr.write(f"{utc_now()} {self.address_string()} {fmt % args}\n")


class BridgeServer(ThreadingHTTPServer):
    def __init__(self, address: tuple[str, int], state: BridgeState) -> None:
        super().__init__(address, Handler)
        self.state = state


def self_test() -> int:
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        (root / "forward.secret").write_text("forward-secret")
        (root / "kshift.secret").write_text("kshift-secret")
        args = argparse.Namespace(
            forward_secret_file=root / "forward.secret",
            kshift_secret_file=root / "kshift.secret",
            installation_id=123,
            installation_source="local-verified-app-config",
            repository_id=456,
            connection_id="connection",
            run_id="self-test",
            target_url="http://127.0.0.1:1",
            ca_file="",
            audit_file=root / "audit.jsonl",
            events_dir=root / "events",
        )
        server = BridgeServer(("127.0.0.1", 0), BridgeState(args))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"

        def hook(event: str, payload: dict[str, Any]) -> int:
            body = json.dumps(payload).encode()
            request = Request(
                base + "/hooks",
                data=body,
                method="POST",
                headers={
                    "Content-Type": "application/json",
                    "X-GitHub-Delivery": str(uuid.uuid4()),
                    "X-GitHub-Event": event,
                    "X-GitHub-Hook-Installation-Target-Type": "repository",
                    "X-GitHub-Hook-Installation-Target-Id": str(args.repository_id),
                    "X-Hub-Signature-256": signature(server.state.forward_secret, body),
                },
            )
            try:
                with urlopen(request, timeout=2) as response:
                    return response.status
            except __import__("urllib.error").error.HTTPError as error:
                return error.code

        try:
            assert hook("ping", {"repository": {"id": args.repository_id}}) == 204
            assert hook("issues", {"repository": {"id": args.repository_id}, "action": "edited", "issue": {"number": 9}}) == 409
            control = Request(
                base + "/control",
                data=json.dumps({"arm": {"scenario": "t", "delivery_id": "d", "event": "issues", "issue_number": 9, "action": "edited"}}).encode(),
                method="POST",
                headers={"Content-Type": "application/json"},
            )
            with urlopen(control, timeout=2) as response:
                assert response.status == 200
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)
    print("webhook_bridge.py self-test: PASS")
    return 0


def main() -> int:
    if "--self-test" in sys.argv:
        return self_test()
    parser = argparse.ArgumentParser()
    parser.add_argument("--listen", default="127.0.0.1:7445")
    parser.add_argument("--target-url", required=True)
    parser.add_argument("--ca-file", required=True)
    parser.add_argument("--forward-secret-file", type=Path, required=True)
    parser.add_argument("--kshift-secret-file", type=Path, required=True)
    parser.add_argument("--installation-id", type=int, required=True)
    parser.add_argument("--installation-source", choices=["local-verified-app-config"], required=True)
    parser.add_argument("--repository-id", type=int, required=True)
    parser.add_argument("--connection-id", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--audit-file", type=Path, required=True)
    parser.add_argument("--events-dir", type=Path, required=True)
    args = parser.parse_args()
    host, port = args.listen.rsplit(":", 1)
    server = BridgeServer((host, int(port)), BridgeState(args))
    print(json.dumps({"listening": args.listen, "target": args.target_url}), flush=True)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
