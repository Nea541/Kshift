#!/usr/bin/env python3
"""Record installation-scoped GitHub rate status without persisting credentials."""

from __future__ import annotations

import argparse
import base64
import json
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


API = "https://api.github.com"
USER_AGENT = "Kshift-Acceptance-334"


def b64url(value: bytes) -> str:
    return base64.urlsafe_b64encode(value).rstrip(b"=").decode("ascii")


def iso_timestamp(value: int | float | None) -> str | None:
    if value is None:
        return None
    return datetime.fromtimestamp(float(value), timezone.utc).isoformat()


def request_json(
    url: str,
    *,
    method: str = "GET",
    token: str | None = None,
    payload: dict[str, Any] | None = None,
) -> dict[str, Any]:
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": USER_AGENT,
        "X-GitHub-Api-Version": "2022-11-28",
    }
    data = None
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if payload is not None:
        data = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        # Never include response headers or request credentials in the evidence.
        detail = error.read(2048).decode("utf-8", "replace")
        raise RuntimeError(f"GitHub API {method} {url} returned HTTP {error.code}: {detail}") from None
    except (urllib.error.URLError, TimeoutError) as error:
        raise RuntimeError(f"GitHub API {method} {url} failed: {error}") from None


def app_jwt(app_id: int, private_key: Path) -> str:
    now = int(time.time())
    header = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
    claims = b64url(
        json.dumps(
            {"iat": now - 60, "exp": now + 540, "iss": str(app_id)},
            separators=(",", ":"),
        ).encode()
    )
    signing_input = f"{header}.{claims}".encode("ascii")
    signed = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", str(private_key)],
        input=signing_input,
        capture_output=True,
        check=False,
    )
    if signed.returncode != 0:
        raise RuntimeError("failed to sign GitHub App JWT with the configured private key")
    return f"{header}.{claims}.{b64url(signed.stdout)}"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--stage", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--minimum", type=int, required=True)
    args = parser.parse_args()

    result: dict[str, Any] = {
        "schema": "kshift.acceptance-334.installation-rate.v1",
        "stage": args.stage,
        "checked_at": datetime.now(timezone.utc).isoformat(),
        "minimum_required": args.minimum,
        "available": False,
        "passed": False,
    }
    try:
        state = json.loads(args.state.read_text(encoding="utf-8"))
        app_id = int(state["app_id"])
        installation_id = int(state["installation_id"])
        private_key = Path(state["private_key_path"])
        if not private_key.is_file():
            raise RuntimeError("GitHub App private key path is not a regular file")
        jwt = app_jwt(app_id, private_key)
        installation = request_json(
            f"{API}/app/installations/{installation_id}",
            token=jwt,
        )
        if int(installation.get("id", 0)) != installation_id:
            raise RuntimeError("GitHub App installation lookup did not match the configured installation")
        token_response = request_json(
            f"{API}/app/installations/{installation_id}/access_tokens",
            method="POST",
            token=jwt,
            payload={},
        )
        installation_token = token_response.get("token")
        if not installation_token:
            raise RuntimeError("GitHub installation token response did not contain a token")
        limits = request_json(f"{API}/rate_limit", token=installation_token)
        core = (limits.get("resources") or {}).get("core") or {}
        remaining = int(core["remaining"])
        reset = int(core["reset"])
        result.update(
            {
                "available": True,
                "installation_id": installation_id,
                "limit": int(core["limit"]),
                "remaining": remaining,
                "reset": reset,
                "reset_at": iso_timestamp(reset),
                "used": int(core.get("used", int(core["limit"]) - remaining)),
            }
        )
        result["passed"] = remaining >= args.minimum
    except (KeyError, TypeError, ValueError, RuntimeError, OSError, json.JSONDecodeError) as error:
        result["error"] = str(error)
        result["passed"] = False

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    if result.get("available"):
        print(
            "installation_rate "
            f"stage={args.stage} remaining={result['remaining']} "
            f"limit={result['limit']} reset={result['reset_at']} "
            f"minimum={args.minimum} passed={str(result['passed']).lower()}"
        )
    else:
        print(f"installation_rate stage={args.stage} unavailable error={result.get('error')}", file=sys.stderr)
    if not result["passed"]:
        reset = result.get("reset_at") or "unknown"
        print(
            f"installation rate gate failed at {args.stage}: "
            f"remaining={result.get('remaining', 'unknown')} minimum={args.minimum} reset={reset}",
            file=sys.stderr,
        )
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
