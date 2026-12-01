#!/usr/bin/env python3
"""Check literal Rust compiler selectors without evaluating build scripts."""

from pathlib import Path
import re
import sys


MOVING = r"(?:stable|beta|nightly)"
VERSION = r"\d+\.\d+(?:\.\d+)?"
SELECTOR = rf"(?:{MOVING}|{VERSION})(?![\w.])"
YAML_KEY = r"(?:RUSTUP_TOOLCHAIN|toolchain)['\"]?\s*:"
QUOTED = r"'[^']*'|\"(?:[^\"\\]|\\.)*\""
RULES = (
    re.compile(r"\bdtolnay/rust-toolchain@(?![0-9a-f]{40}(?![\w-]))"),
    re.compile(rf"\b(?:{YAML_KEY}|RUSTUP_TOOLCHAIN['\"]?\s*=)\s*['\"]?{SELECTOR}"),
    re.compile(rf"(?<![\w.-])toolchains[/\\](?:{MOVING}|{VERSION})(?=[/\\-])"),
    re.compile(rf"\b(?:cargo|rustc|rustfmt|clippy-driver)\s+['\"]?\+{SELECTOR}"),
    re.compile(rf"\brustup\s+(?:run|default|install|toolchain\s+install|override\s+set)\s+['\"]?{SELECTOR}"),
    re.compile(
        rf"\brustup\s+which\s+(?:(?:{QUOTED}|[^\s;&|()]+)\s+)?"
        rf"--toolchain(?:\s+|=)['\"]?{SELECTOR}"
    ),
)
YAML_VALUE_FOLLOWS = re.compile(rf"\s*(?:-\s+)?['\"]?{YAML_KEY}\s*(?:[|>][-+]?)?\s*")
YAML_LITERAL_SELECTOR = re.compile(rf"\s*(['\"]?){SELECTOR}(?:-[\w.-]+)?\1\s*")
MESSAGE_COMMAND = re.compile(
    r"\s*(?:(?:-\s+)?run:\s*)?[@+-]*(?:(?:then|do|else)\s+)?"
    r"(?:(?:echo|printf|print|warn|warning|(?P<ps>write-(?:debug|error|host|information|output|verbose|warning)))(?=\s|\()"
    r"|(?P<make>\$\((?:info|warning)\s))",
    re.IGNORECASE,
)
SEGMENT_TOKEN = re.compile(rf"{QUOTED}|\\.|[;&|]")
QUOTED_TOKEN = re.compile(rf"{QUOTED}|\\.")
SUBSTITUTION = re.compile(r"(?<!\\)\$\(([^()]*)\)|(?<!\\)`([^`]+)`")


def without_comment(line, continuation, allow_block, in_block):
    # Preserve code on either side of a PowerShell block comment.
    code = []
    quote = None
    i = 0
    while i < len(line):
        char = line[i]
        if in_block:
            close = line.find("#>", i)
            if close == -1:
                break
            i = close + 2
            in_block = False
            continue
        if char == continuation and quote != "'" and i + 1 < len(line):
            code.append(line[i:i + 2])
            i += 2
            continue
        if quote is not None:
            if char == quote:
                quote = None
        elif char in ("'", '"'):
            quote = char
        elif allow_block and line.startswith("<#", i):
            in_block = True
            code.append(" ")
            i += 2
            continue
        elif char == "#" and (i == 0 or line[i - 1].isspace() or line[i - 1] in ";|&()"):
            break
        code.append(char)
        i += 1
    return "".join(code), in_block


def logical_lines(lines, powershell, yaml):
    """Keep the first source line of each command when removing continuations."""
    in_block = False
    start = 1
    pending = ""
    continuation = "`" if powershell else "\\"
    for number, line in enumerate(lines, 1):
        code, in_block = without_comment(line, continuation, powershell or yaml, in_block)
        if (len(code) - len(code.rstrip(continuation))) % 2:
            pending += code[:-1]
        else:
            if (pending + code).strip():
                yield start, pending + code
            start = number + 1
            pending = ""
    if pending.strip():
        yield start, pending


def command_segments(code):
    start = 0
    for match in SEGMENT_TOKEN.finditer(code):
        if match.group() in (";", "&", "|"):
            yield code[start:match.start()]
            start = match.end()
    yield code[start:]


def selector_in_command(code, powershell):
    for segment in command_segments(code):
        message = MESSAGE_COMMAND.match(segment)
        if message:
            # Output text isn't a command. Keep executable substitutions in its arguments.
            args = segment[message.end():]
            if message.group("make"):
                commands = re.findall(r"\$\(shell\s+([^()]*)\)", args)
            else:
                args = QUOTED_TOKEN.sub(lambda m: "" if m.group().startswith("'") else m.group(), args)
                shell_backticks = not (powershell or message.group("ps"))
                commands = [shell or ticks for shell, ticks in SUBSTITUTION.findall(args) if shell or shell_backticks]
        else:
            commands = [segment]
        if any(rule.search(command) for command in commands for rule in RULES):
            return True
    return False


def violations(root):
    paths = [root / name for name in ("Makefile", "project.yml") if (root / name).is_file()]
    for directory in (".github", "deploy", "release", "scripts"):
        paths.extend(
            path for path in (root / directory).rglob("*")
            if path.is_file() and path.suffix in {".yml", ".yaml", ".sh", ".ps1"}
        )
    for path in sorted(paths):
        powershell = path.suffix == ".ps1"
        yaml = path.suffix in {".yml", ".yaml"}
        lines = list(logical_lines(path.read_text(encoding="utf-8").splitlines(), powershell, yaml))
        for index, (number, code) in enumerate(lines):
            if yaml and YAML_VALUE_FOLLOWS.fullmatch(code) and index + 1 < len(lines):
                _, value = lines[index + 1]
                indent = len(code) - len(code.lstrip())
                if len(value) - len(value.lstrip()) > indent and YAML_LITERAL_SELECTOR.fullmatch(value):
                    yield f"{path.relative_to(root)}:{number}: {code.strip()} {value.strip()}"
                    continue
            if selector_in_command(code, powershell):
                yield f"{path.relative_to(root)}:{number}: {code.strip()}"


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
