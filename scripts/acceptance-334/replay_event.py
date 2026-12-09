#!/usr/bin/env python3
"""Replay a captured gh-webhook delivery through the local acceptance bridge."""

from __future__ import annotations

import argparse
import base64
import json
import sys
import urllib.request
import urllib.error
import uuid
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("capture", type=Path)
    parser.add_argument("--bridge-url", required=True)
    parser.add_argument("--new-delivery", action="store_true")
    parser.add_argument("--delivery-id", default=None)
    parser.add_argument("--tamper-signature", action="store_true")
    args = parser.parse_args()
    record = json.loads(args.capture.read_text(encoding="utf-8"))
    headers = record["headers"]
    body = base64.b64decode(record["body_base64"])
    delivery = args.delivery_id or (str(uuid.uuid4()) if args.new_delivery else record["delivery_id"])
    signature = headers["x-hub-signature-256"]
    if args.tamper_signature:
        signature = "sha256=" + ("0" * 64)
    request = urllib.request.Request(
        args.bridge_url.rstrip("/") + "/hooks",
        method="POST",
        data=body,
        headers={
            "Content-Type": "application/json",
            "X-GitHub-Delivery": delivery,
            "X-GitHub-Event": headers["x-github-event"],
            "X-GitHub-Hook-Installation-Target-Type": headers[
                "x-github-hook-installation-target-type"
            ],
            "X-GitHub-Hook-Installation-Target-Id": headers[
                "x-github-hook-installation-target-id"
            ],
            "X-Hub-Signature-256": signature,
            "User-Agent": "Kshift-Acceptance-334-Replay/1",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            print(json.dumps({"status": response.status, "delivery_id": delivery, "accepted": True}))
            return 0
    except urllib.error.HTTPError as error:
        print(json.dumps({"status": error.code, "delivery_id": delivery, "accepted": False}))
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
