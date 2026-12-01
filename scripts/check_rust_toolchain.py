#!/usr/bin/env python3
"""Check literal Rust compiler selectors without evaluating build scripts."""

import json
from pathlib import Path
import re
import subprocess
import sys


MOVING = r"(?:stable|beta|nightly)"
VERSION = r"\d+\.\d+(?:\.\d+)?"
SELECTOR = rf"(?:{MOVING}|{VERSION})(?:-[\w.-]+)?"
SELECTED = re.compile(SELECTOR)
TOOLCHAIN_PATH = re.compile(rf"(?<![\w.-])toolchains[/\\](?:{MOVING}|{VERSION})(?=[/\\-])")
RUSTUP_ASSIGNMENT = re.compile(rf"\bRUSTUP_TOOLCHAIN\s*=\s*{SELECTOR}(?![\w.])")
ACTION_REF = re.compile(r"\bdtolnay/rust-toolchain@(?![0-9a-f]{40}(?![\w-]))")
PROXIES = {"cargo", "rustc", "rustfmt", "clippy-driver"}
OUTPUT_COMMANDS = {"echo", "printf", "print", "warn", "warning"} | {
    f"write-{name}" for name in ("debug", "error", "host", "information", "output", "verbose", "warning")
}
RUSTUP_COMMANDS = (("run",), ("default",), ("install",), ("toolchain", "install"), ("override", "set"))
YAML_HELPER = Path(__file__).with_name("rust_toolchain_yaml.rb")


def without_comment(line, continuation, powershell, in_block):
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
        elif powershell and line.startswith("<#", i):
            in_block = True
            code.append(" ")
            i += 2
            continue
        elif char == "#" and (i == 0 or line[i - 1].isspace() or line[i - 1] in ";|&()"):
            break
        code.append(char)
        i += 1
    return "".join(code), in_block, quote != "'" and i == len(line)


def logical_lines(lines, powershell):
    """Keep the first source line of each command when removing continuations."""
    in_block = False
    start = None
    pending = []
    continuation = "`" if powershell else "\\"
    for number, line in lines:
        code, in_block, can_continue = without_comment(line, continuation, powershell, in_block)
        if start is None:
            start = number
        if can_continue and (len(code) - len(code.rstrip(continuation))) % 2:
            pending.append(code[:-1])
        else:
            pending.append(code)
            if any(part.strip() for part in pending):
                yield start, "".join(pending)
            start, pending = None, []
    if any(part.strip() for part in pending):
        yield start, "".join(pending)


class ShellWords:
    """Walk literal words, parsing executable groups independently of their outer command."""

    def __init__(self, text, powershell):
        self.text = text
        self.pos = 0
        self.powershell = powershell
        self.escape = "`" if powershell else "\\"
        self.commands = []

    def peek(self):
        return self.text[self.pos:self.pos + 1]

    def take(self):
        char = self.peek()
        self.pos += 1
        return char

    def substitution(self, stop=None):
        if self.text.startswith("$(", self.pos):
            self.pos += 2
            self.scan(stop=")")
            return True
        if not self.powershell and self.peek() == "`" and stop != "`":
            self.pos += 1
            self.scan(stop="`")
            return True
        return False

    def quoted(self):
        quote = self.take()
        literal = []
        while self.peek():
            if self.peek() == quote:
                self.take()
                if not self.powershell or self.peek() != quote:
                    break
                literal.append(self.take())  # PowerShell doubles quotes inside a quoted word.
            elif quote == '"' and self.peek() == self.escape:
                self.take()
                if self.powershell or self.peek() in ('"', '$', '`', '\\'):
                    literal.append(self.take())
                else:
                    literal.append(self.escape)
            elif quote == '"' and self.substitution():
                literal.append("<dynamic>")
            else:
                literal.append(self.take())
        return "".join(literal)

    def word(self, stop):
        parts = []
        while (char := self.peek()) and char != stop and not char.isspace():
            if self.substitution(stop):
                parts.append("<dynamic>")
            elif char in ";|&()":
                break
            elif char in "'\"":
                parts.append(self.quoted())
            elif char == self.escape:
                self.take()
                escaped = self.take()
                parts.append(escaped)
                # An escaped dollar does not start a substitution. Keep the
                # following parenthesis in the same literal word so a message
                # such as `Write-Warning literal:`$(cargo +stable)` is not
                # mistaken for an executed expression.
                if escaped == "$" and self.peek() == "(":
                    parts.append(self.take())
            else:
                parts.append(self.take())
        return "".join(parts)

    def scan(self, stop=None):
        words = []
        while (char := self.peek()) and char != stop:
            if char == "(":
                self.take()
                self.scan(stop=")")
                words.append("<expression>")
            elif char in ";|&)":
                self.take()
                if words:
                    self.commands.append(words)
                    words = []
            elif char.isspace():
                self.take()
            else:
                words.append(self.word(stop))
        if words:
            self.commands.append(words)
        if stop is not None and self.peek() == stop:
            self.take()
        return self.commands


def command_name(word):
    return re.split(r"[/\\]", word.lstrip("@+-"))[-1].lower().removesuffix(".exe")


def selects_toolchain(words):
    # Do not inspect output arguments as commands; their executable substitutions
    # were returned separately by the lexer. Still scan any preceding assignments.
    index = 0
    while index < len(words) and (words[index] in {"then", "do", "else"} or "=" in words[index]):
        index += 1
    if index < len(words) and command_name(words[index]) in OUTPUT_COMMANDS:
        words = words[:index]
    if RUSTUP_ASSIGNMENT.search(" ".join(words)) or any(TOOLCHAIN_PATH.search(word) for word in words):
        return True
    for index, word in enumerate(words):
        name = command_name(word)
        args = words[index + 1:]
        if name in PROXIES and args and args[0].startswith("+") and SELECTED.fullmatch(args[0][1:]):
            return True
        if name == "rustup" and args:
            for prefix in RUSTUP_COMMANDS:
                size = len(prefix)
                if len(args) > size and tuple(args[:size]) == prefix and SELECTED.fullmatch(args[size]):
                    return True
            if args[0] == "which":
                for position, option in enumerate(args[1:], 1):
                    if option.startswith("--toolchain=") and SELECTED.fullmatch(option.split("=", 1)[1]):
                        return True
                    if option == "--toolchain" and position + 1 < len(args) and SELECTED.fullmatch(args[position + 1]):
                        return True
    return False


def selector_in_command(code, powershell, makefile=False):
    if makefile and re.match(r"\s*\$\((?:info|warning)\s", code):
        # GNU Make diagnostics print literal backticks; only $(shell ...) executes.
        return any(selector_in_command(body, False) for body in re.findall(r"\$\(shell\s+([^()]*)\)", code))
    return any(selects_toolchain(words) for words in ShellWords(code, powershell).scan())


def yaml_records(paths):
    if not paths:
        return {}
    try:
        result = subprocess.run(["ruby", str(YAML_HELPER), *map(str, paths)], capture_output=True, text=True, check=True)
    except FileNotFoundError as error:
        raise ValueError("Ruby with Psych is required to decode workflow YAML") from error
    except subprocess.CalledProcessError as error:
        raise ValueError(error.stderr.strip() or "could not decode workflow YAML") from error
    return json.loads(result.stdout)


def yaml_violations(records):
    for record in records:
        if "shell" in record:
            shell = record["shell"].split()
            powershell = bool(shell and command_name(shell[0]) in {"pwsh", "powershell"})
            for number, code in logical_lines(record["lines"], powershell):
                if selector_in_command(code, powershell):
                    yield number, code.strip()
        else:
            key, value = record["key"], record["value"].strip()
            if ((key in {"RUSTUP_TOOLCHAIN", "toolchain"} and SELECTED.fullmatch(value.strip("'\"")))
                    or (key == "uses" and ACTION_REF.search(value))
                    or (key not in {"name", "description"} and TOOLCHAIN_PATH.search(value))):
                yield record["number"], f"{key}: {value}"


def violations(root):
    paths = [root / name for name in ("Makefile", "project.yml") if (root / name).is_file()]
    for directory in (".github", "deploy", "release", "scripts"):
        paths.extend(
            path for path in (root / directory).rglob("*")
            if path.is_file() and path.suffix in {".yml", ".yaml", ".sh", ".ps1"}
        )
    yaml = yaml_records([path for path in sorted(paths) if path.suffix in {".yml", ".yaml"}])
    for path in sorted(paths):
        if str(path) in yaml:
            found = yaml_violations(yaml[str(path)])
        else:
            powershell = path.suffix == ".ps1"
            lines = enumerate(path.read_text(encoding="utf-8").splitlines(), 1)
            found = ((number, code.strip()) for number, code in logical_lines(lines, powershell)
                     if selector_in_command(code, powershell, makefile=path.name == "Makefile"))
        for number, code in sorted(found):
            yield f"{path.relative_to(root)}:{number}: {code}"


def main():
    try:
        errors = list(violations(Path(__file__).resolve().parent.parent))
    except (OSError, ValueError) as error:
        print(f"QA-RUST-001: {error}", file=sys.stderr)
        return 1
    if errors:
        print("QA-RUST-001: resolve the Rust compiler from rust-toolchain.toml:", file=sys.stderr)
        print(*errors, sep="\n", file=sys.stderr)
        print("Use ./scripts/rust-toolchain.sh run COMMAND locally or ./.github/actions/setup-rust in CI.", file=sys.stderr)
        return 1
    print("Rust toolchain selectors follow QA-RUST-001")
    return 0


if __name__ == "__main__":
    sys.exit(main())
