#!/usr/bin/env python3
"""Prevent Rust compiler selectors from bypassing rust-toolchain.toml."""

from pathlib import Path
import re
import sys


MOVING = r"(?:stable|beta|nightly)"
VERSION = r"\d+\.\d+(?:\.\d+)?"
SELECTOR = rf"(?:{MOVING}|{VERSION})(?![\w.])"
RULES = (
    re.compile(r"\bdtolnay/rust-toolchain@(?![0-9a-f]{40}(?![\w-]))"),
    re.compile(rf"\b(?:RUSTUP_TOOLCHAIN\s*[:=]\s*|toolchain:\s*)['\"]?{SELECTOR}"),
    re.compile(rf"[/\\]toolchains[/\\](?:{MOVING}|{VERSION})(?=[/\\-])"),
    re.compile(rf"\b(?:cargo|rustc|rustfmt|clippy-driver)\s+['\"]?\+{SELECTOR}"),
    re.compile(rf"\brustup\s+(?:run|default|install|toolchain\s+install|override\s+set)\s+['\"]?{SELECTOR}"),
)


def violations(root):
    paths = [root / "Makefile"]
    for directory in (".github", "deploy", "release", "scripts"):
        paths.extend(
            path for path in (root / directory).rglob("*")
            if path.is_file() and path.suffix in {".yml", ".yaml", ".sh", ".ps1"}
        )
    for path in sorted(paths):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if any(rule.search(line) for rule in RULES):
                yield f"{path.relative_to(root)}:{number}: {line.strip()}"


def main():
    errors = list(violations(Path(__file__).resolve().parent.parent))
    if errors:
        print("QA-RUST-001: resolve the Rust compiler from rust-toolchain.toml:", file=sys.stderr)
        print(*errors, sep="\n", file=sys.stderr)
        return 1
    print("Rust toolchain selectors follow QA-RUST-001")
    return 0


if __name__ == "__main__":
    sys.exit(main())
