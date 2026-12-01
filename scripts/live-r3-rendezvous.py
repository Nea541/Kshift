#!/usr/bin/env python3
"""One-shot, loopback-only handshake for the iOS stale-preview fixture."""

from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import secrets
import subprocess
import sys
import time


def main(directory, fixture, client):
    route = "/" + secrets.token_hex(16) + "/ready"
    completed = False
    error = None

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            # Do not echo the temporary capability URL.
            pass

        def do_POST(self):
            nonlocal completed, error
            if self.path != route:
                self.send_error(404)
                return
            try:
                with (directory / "competing.json").open("wb") as output:
                    subprocess.run([client, "--r3-probe", fixture], stdout=output, check=True, timeout=15)
            except (OSError, subprocess.SubprocessError) as cause:
                error = cause
                self.send_error(500)
                return
            completed = True
            # The response is the continue signal. The previous preview remains
            # open in XCTest while this handler commits and captures the snapshot.
            self.send_response(204)
            self.end_headers()

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        server.timeout = 1
        (directory / "rendezvous.url").write_text(f"http://127.0.0.1:{server.server_port}{route}\n")
        deadline = time.monotonic() + 600
        while not completed and error is None and time.monotonic() < deadline:
            server.handle_request()
    if not completed:
        sys.exit(f"iOS stale-preview rendezvous failed: {error or 'no ready request'}")


if __name__ == "__main__":
    main(Path(sys.argv[1]), sys.argv[2], sys.argv[3])
