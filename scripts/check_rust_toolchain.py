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
    re.compile(rf"\b(?:RUSTUP_TOOLCHAIN['\"]?\s*[:=]|toolchain['\"]?\s*:)\s*['\"]?{SELECTOR}"),
    re.compile(rf"(?<![\w.-])toolchains[/\\](?:{MOVING}|{VERSION})(?=[/\\-])"),
    re.compile(rf"\b(?:cargo|rustc|rustfmt|clippy-driver)\s+['\"]?\+{SELECTOR}"),
    re.compile(rf"\brustup\s+(?:run|default|install|toolchain\s+install|override\s+set)\s+['\"]?{SELECTOR}"),
    re.compile(rf"\brustup\s+which\s+--toolchain(?:\s+|=)['\"]?{SELECTOR}"),
)


def without_comment(line):
    # All scanned formats use # for comments. Don't truncate quoted text or escaped #.
    quote = None
    for match in re.finditer(r"\\.|['\"#]", line):
        token = match.group()
        if quote:
            if token == quote:
                quote = None
        elif token in ("'", '"'):
            quote = token
        elif token == "#":
            index = match.start()
            if index == 0 or line[index - 1].isspace() or line[index - 1] in ";|&()":
                return line[:index]
    return line


def violations(root):
    paths = [root / name for name in ("Makefile", "project.yml") if (root / name).is_file()]
    for directory in (".github", "deploy", "release", "scripts"):
        paths.extend(
            path for path in (root / directory).rglob("*")
            if path.is_file() and path.suffix in {".yml", ".yaml", ".sh", ".ps1"}
        )
    for path in sorted(paths):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            code = without_comment(line)
            if any(rule.search(code) for rule in RULES):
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
