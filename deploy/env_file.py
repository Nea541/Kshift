#!/usr/bin/env python3
"""Strictly parse and execute with Kshift deployment environment files.

The deployment environment contains database URLs and filesystem paths.  It is
data, not shell code: this helper never evaluates substitutions, globs, or
commands from the file.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import socket
import stat
import sys
import time
from pathlib import Path


KEY_PATTERN = re.compile(r"^KSHIFT_[A-Z0-9_]+$")
ALLOWED_NON_PREFIX_KEYS = {"PATH"}
SAFE_INHERITED_ENV = {
    "HOME",
    "LANG",
    "LC_ALL",
    "LC_CTYPE",
    "PATH",
    "TMPDIR",
    "TZ",
}


class EnvironmentFileError(ValueError):
    pass


def _read_secure_file(path: Path) -> str:
    try:
        metadata = path.lstat()
    except OSError as error:
        raise EnvironmentFileError(f"cannot stat environment file: {path}") from error
    if stat.S_ISLNK(metadata.st_mode):
        raise EnvironmentFileError("environment file must not be a symbolic link")
    if not stat.S_ISREG(metadata.st_mode):
        raise EnvironmentFileError("environment file must be a regular file")
    if stat.S_IMODE(metadata.st_mode) not in {0o400, 0o600}:
        raise EnvironmentFileError("environment file mode must be 0400 or 0600")
    try:
        return path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as error:
        raise EnvironmentFileError(f"cannot read environment file: {path}") from error


def parse_environment_file(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for line_number, raw_line in enumerate(_read_secure_file(path).splitlines(), 1):
        if not raw_line.strip() or raw_line.lstrip().startswith("#"):
            continue
        try:
            tokens = shlex.split(raw_line, comments=True, posix=True)
        except ValueError as error:
            raise EnvironmentFileError(
                f"invalid environment syntax on line {line_number}: {error}"
            ) from error
        if tokens and tokens[0] == "export":
            tokens = tokens[1:]
        if len(tokens) != 1 or "=" not in tokens[0]:
            raise EnvironmentFileError(
                f"line {line_number} must contain exactly one KEY=VALUE assignment"
            )
        key, value = tokens[0].split("=", 1)
        if not KEY_PATTERN.fullmatch(key) and key not in ALLOWED_NON_PREFIX_KEYS:
            raise EnvironmentFileError(
                f"line {line_number} has a disallowed variable name: {key!r}"
            )
        if "\x00" in value:
            raise EnvironmentFileError(f"line {line_number} contains a NUL byte")
        if key in values:
            raise EnvironmentFileError(f"duplicate variable on line {line_number}: {key}")
        values[key] = value
    if not values:
        raise EnvironmentFileError("environment file contains no assignments")
    return values


def _required_keys(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--require", action="append", default=[], metavar="KEY")


def _validate(path: Path, required: list[str]) -> None:
    values = parse_environment_file(path)
    missing = [key for key in required if not values.get(key)]
    if missing:
        raise EnvironmentFileError("missing required values: " + ", ".join(missing))


def _get(path: Path, name: str) -> str:
    values = parse_environment_file(path)
    if name not in values:
        raise EnvironmentFileError(f"variable is not set: {name}")
    return values[name]


def _exec(path: Path, command: list[str]) -> None:
    if command and command[0] == "--":
        command = command[1:]
    if not command:
        raise EnvironmentFileError("an executable is required after --")
    values = parse_environment_file(path)
    environment = {
        key: value for key, value in os.environ.items() if key in SAFE_INHERITED_ENV
    }
    environment.update(values)
    try:
        os.execvpe(command[0], command, environment)
    except OSError as error:
        raise EnvironmentFileError(f"cannot execute {command[0]}: {error}") from error


def _split_bind_address(value: str) -> tuple[str, int]:
    if value.startswith("[") and "]:" in value:
        host, port_text = value[1:].rsplit("]:", 1)
    else:
        try:
            host, port_text = value.rsplit(":", 1)
        except ValueError as error:
            raise EnvironmentFileError("KSHIFT_BIND_ADDR must be HOST:PORT") from error
    try:
        port = int(port_text)
    except ValueError as error:
        raise EnvironmentFileError("KSHIFT_BIND_ADDR has an invalid port") from error
    if not 1 <= port <= 65535:
        raise EnvironmentFileError("KSHIFT_BIND_ADDR port must be between 1 and 65535")
    if host in {"", "0.0.0.0"}:
        host = "127.0.0.1"
    elif host in {"::", "[::]"}:
        host = "::1"
    return host, port


def _check_listener(path: Path, timeout_seconds: float) -> dict[str, object]:
    values = parse_environment_file(path)
    bind_address = values.get("KSHIFT_BIND_ADDR", "127.0.0.1:7443")
    host, port = _split_bind_address(bind_address)
    deadline = time.monotonic() + timeout_seconds
    last_error = ""
    while True:
        try:
            with socket.create_connection((host, port), timeout=1.0):
                return {"status": "passed", "host": host, "port": port}
        except OSError as error:
            last_error = str(error)
        if time.monotonic() >= deadline:
            raise EnvironmentFileError(
                f"listener did not accept connections at {host}:{port}: {last_error}"
            )
        time.sleep(0.2)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="env_file.py")
    subparsers = parser.add_subparsers(dest="command", required=True)

    validate_parser = subparsers.add_parser("validate")
    validate_parser.add_argument("--file", type=Path, required=True)
    _required_keys(validate_parser)

    get_parser = subparsers.add_parser("get")
    get_parser.add_argument("--file", type=Path, required=True)
    get_parser.add_argument("--name", required=True)

    exec_parser = subparsers.add_parser("exec")
    exec_parser.add_argument("--file", type=Path, required=True)
    exec_parser.add_argument("executable", nargs=argparse.REMAINDER)

    listener_parser = subparsers.add_parser("check-listener")
    listener_parser.add_argument("--file", type=Path, required=True)
    listener_parser.add_argument("--timeout", type=float, default=10.0)
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        if args.command == "validate":
            _validate(args.file, args.require)
        elif args.command == "get":
            print(_get(args.file, args.name))
        elif args.command == "exec":
            _exec(args.file, args.executable)
        elif args.command == "check-listener":
            print(json.dumps(_check_listener(args.file, args.timeout), sort_keys=True))
        else:
            parser.error(f"unsupported command: {args.command}")
    except EnvironmentFileError as error:
        print(f"env_file.py: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
