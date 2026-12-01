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
RUSTUP_COMMANDS = (("run",), ("default",), ("install",), ("toolchain", "install"), ("override", "set"))
REDIRECTION = re.compile(r"^(?:\d*|&)?(?:>>?|<<?|<>|>&|<&)(.*)$")
YAML_HELPER = Path(__file__).with_name("rust_toolchain_yaml.rb")


class ShellFrame:
    def __init__(self, kind):
        self.kind = kind
        self.quote = None
        self.words = []
        self.word = None
        self.word_line = None
        self.command_line = None
        self.escaped_dollar = False


class ShellParser:
    """Tokenize the executable portions of literal shell snippets."""

    CONTROL_WORDS = {
        "!", "case", "coproc", "do", "done", "elif", "else", "esac", "fi",
        "for", "function", "if", "in", "select", "then", "until", "while", "{", "}",
    }
    ASSIGNMENT = re.compile(r"^(?:\$env:)?[A-Za-z_][A-Za-z0-9_]*=")
    WRAPPERS = {"builtin", "command", "env", "exec", "nice", "nohup", "stdbuf", "sudo", "time", "xargs"}
    WRAPPER_OPTIONS_WITH_VALUE = {
        "builtin": set(),
        "command": set(),
        "env": {"-u", "--unset", "-C", "--chdir", "-S", "--split-string"},
        "exec": {"-a"},
        "nice": {"-n", "--adjustment"},
        "nohup": set(),
        "stdbuf": {"-i", "--input", "-o", "--output", "-e", "--error"},
        "sudo": {
            "-u", "--user", "-g", "--group", "-h", "--host", "-p", "--prompt",
            "-C", "--close-from", "-T", "--command-timeout", "-r", "--role",
            "-t", "--type", "-D", "--chdir", "-R", "--chroot",
        },
        "time": {"-f", "--format", "-o", "--output"},
        "xargs": {
            "-a", "--arg-file", "-d", "--delimiter", "-E", "-e", "-I", "-i",
            "-L", "-l", "-n", "--max-args", "-P", "--max-procs", "-s", "--max-chars",
        },
    }

    def __init__(self, powershell):
        self.powershell = powershell
        self.escape = "`" if powershell else "\\"
        self.frames = [ShellFrame("root")]
        self.here_string = None
        self.in_block_comment = False
        self.commands = []

    def _ensure_word(self, frame, line):
        if frame.word is None:
            frame.word = []
            frame.word_line = line
        if frame.command_line is None:
            frame.command_line = line

    def _append(self, frame, text, line):
        self._ensure_word(frame, line)
        frame.word.append(text)

    def _end_word(self, frame):
        if frame.word is not None:
            frame.words.append("".join(frame.word))
            frame.word = None
            frame.word_line = None

    def _finish_command(self, frame):
        self._end_word(frame)
        if frame.words:
            self.commands.append((frame.command_line, frame.words))
        frame.words = []
        frame.command_line = None

    def _open_substitution(self, kind, line):
        parent = self.frames[-1]
        if parent.kind not in {"here_single", "here_double"}:
            self._append(parent, "<dynamic>", line)
        self.frames.append(ShellFrame(kind))

    def _close_substitution(self, line):
        frame = self.frames.pop()
        self._finish_command(frame)
        if frame.kind == "paren" and self.frames[-1].kind not in {"here_single", "here_double"}:
            self._append(self.frames[-1], "<expression>", line)

    def _start_here_string(self, delimiter):
        self._end_word(self.frames[-1])
        self.here_string = delimiter
        kind = "here_single" if delimiter == "'" else "here_double"
        self.frames.append(ShellFrame(kind))

    def _quoted(self, frame, line, char, i):
        quote = frame.quote
        if char == quote:
            if self.powershell and i + 1 < len(line) and line[i + 1] == quote:
                self._append(frame, quote, line)
                return i + 2
            frame.quote = None
            return i + 1
        if char == self.escape and i + 1 < len(line):
            self._append(frame, line[i + 1], line)
            return i + 2
        if char == "$" and i + 1 < len(line) and line[i + 1] == "(":
            self._open_substitution("substitution", line)
            return i + 2
        if not self.powershell and char == "`":
            self._open_substitution("backtick", line)
            return i + 1
        self._append(frame, char, line)
        return i + 1

    def feed(self, lines):
        for number, line in lines:
            if self.here_string is not None and self.frames[-1].kind in {"here_single", "here_double"}:
                closing = "'@" if self.here_string == "'" else '"@'
                if re.fullmatch(rf"\s*{re.escape(closing)}\s*", line):
                    self.frames.pop()
                    self.here_string = None
                    self._finish_command(self.frames[-1])
                    continue
                if self.frames[-1].kind == "here_single":
                    continue

            frame = self.frames[-1]
            i = 0
            continued = False
            while i < len(line):
                frame = self.frames[-1]
                char = line[i]

                if frame.kind == "here_double":
                    if char == self.escape and i + 1 < len(line):
                        i += 2
                    elif char == "$" and i + 1 < len(line) and line[i + 1] == "(":
                        self._open_substitution("substitution", number)
                        i += 2
                    else:
                        i += 1
                    continue

                if self.in_block_comment:
                    close = line.find("#>", i)
                    if close == -1:
                        break
                    i = close + 2
                    self.in_block_comment = False
                    continue

                if frame.quote is not None:
                    if frame.quote == "'":
                        if char == "'":
                            if self.powershell and i + 1 < len(line) and line[i + 1] == "'":
                                self._append(frame, "'", line)
                                i += 2
                            else:
                                frame.quote = None
                                i += 1
                        else:
                            self._append(frame, char, line)
                            i += 1
                    else:
                        i = self._quoted(frame, line, char, i)
                    continue

                if frame.escaped_dollar and char != "(":
                    frame.escaped_dollar = False
                if char == self.escape:
                    if i + 1 == len(line):
                        continued = True
                        i += 1
                    else:
                        self._append(frame, line[i + 1], line)
                        frame.escaped_dollar = line[i + 1] == "$"
                        i += 2
                    continue
                if frame.escaped_dollar:
                    frame.escaped_dollar = False
                    if not self.powershell:
                        self._append(frame, char, line)
                        i += 1
                        continue

                if self.powershell and line.startswith("<#", i):
                    self.in_block_comment = True
                    i += 2
                    continue
                if (self.powershell and char == "@" and i + 1 < len(line)
                        and line[i + 1] in ("'", '"') and not line[i + 2:].strip()):
                    self._start_here_string(line[i + 1])
                    i = len(line)
                    break
                if char == "#" and frame.word is None:
                    break
                if char in ("'", '"'):
                    self._ensure_word(frame, number)
                    frame.quote = char
                    i += 1
                    continue
                if char == "$" and i + 1 < len(line) and line[i + 1] == "(":
                    self._open_substitution("substitution", number)
                    i += 2
                    continue
                if not self.powershell and char == "`":
                    if frame.kind == "backtick":
                        frame.quote = None
                        self._finish_command(frame)
                        self.frames.pop()
                    else:
                        self._open_substitution("backtick", number)
                    i += 1
                    continue
                if char == "(":
                    self.frames.append(ShellFrame("paren"))
                    i += 1
                    continue
                if char == ")" and frame.kind in {"substitution", "paren"}:
                    self._close_substitution(number)
                    i += 1
                    continue
                if char.isspace():
                    self._end_word(frame)
                    i += 1
                    continue
                if char in ";|&)" and not (
                        char == "&" and ((i + 1 < len(line) and line[i + 1] == ">")
                                         or (i > 0 and line[i - 1] in "<>"))):
                    self._finish_command(frame)
                    i += 1
                    continue
                self._append(frame, char, number)
                i += 1

            if continued:
                continue
            frame = self.frames[-1]
            if frame.kind in {"here_single", "here_double"}:
                continue
            if frame.quote is not None:
                self._append(frame, "\n", number)
            elif not self.in_block_comment:
                self._finish_command(frame)

        while len(self.frames) > 1:
            self._close_substitution(self.frames[-1].word_line or 1)
        self._finish_command(self.frames[0])
        return self.commands


def command_name(word):
    return re.split(r"[/\\]", word.lstrip("@+-"))[-1].lower().removesuffix(".exe")


def _assignment_selects_toolchain(word):
    return bool(RUSTUP_ASSIGNMENT.search(word) or TOOLCHAIN_PATH.search(word))


def _redirection_size(words, index):
    match = REDIRECTION.match(words[index])
    if not match:
        return 0
    return 1 if match.group(1) else min(2, len(words) - index)


def _next_wrapper_command(words, start, options_with_value, disabled_options=None):
    disabled_options = disabled_options or set()
    i = start
    while i < len(words):
        word = words[i]
        if word == "--":
            return i + 1 if i + 1 < len(words) else None
        if word in disabled_options:
            return None
        if word.startswith("-"):
            option = word.split("=", 1)[0]
            i += 2 if option in options_with_value and "=" not in word else 1
            continue
        return i
    return None


def _command_selects_toolchain(words):
    if words and words[0] in {"case", "for", "function", "select"}:
        return False
    i = 0
    while i < len(words):
        while i < len(words):
            redirection = _redirection_size(words, i)
            if redirection:
                i += redirection
                continue
            if words[i] in ShellParser.CONTROL_WORDS or ShellParser.ASSIGNMENT.match(words[i]):
                if ShellParser.ASSIGNMENT.match(words[i]) and _assignment_selects_toolchain(words[i]):
                    return True
                i += 1
                continue
            break
        if i >= len(words):
            return False

        name = command_name(words[i])
        args = words[i + 1:]
        if TOOLCHAIN_PATH.search(words[i]):
            return True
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
        if name in {"declare", "export", "local", "readonly", "typeset"}:
            return any(
                _assignment_selects_toolchain(word)
                for word in words[i + 1:]
                if ShellParser.ASSIGNMENT.match(word)
            )
        if name in {"bash", "dash", "sh", "zsh"}:
            for position, option in enumerate(args):
                if option == "-c" and position + 1 < len(args):
                    nested = ShellParser(False).feed([(1, args[position + 1])])
                    return any(_command_selects_toolchain(command) for _, command in nested)
        if name == "eval":
            nested = ShellParser(False).feed([(1, " ".join(args))])
            return any(_command_selects_toolchain(command) for _, command in nested)
        if name == "find":
            for position, option in enumerate(args):
                if option in {"-exec", "-execdir"} and position + 1 < len(args):
                    return _command_selects_toolchain(args[position + 1:])
            return False
        if name not in ShellParser.WRAPPERS:
            return False

        disabled = {"-v", "-V"} if name == "command" else set()
        next_index = _next_wrapper_command(
            words, i + 1, ShellParser.WRAPPER_OPTIONS_WITH_VALUE[name], disabled,
        )
        if next_index is None:
            return False
        if name == "env":
            while next_index < len(words) and ShellParser.ASSIGNMENT.match(words[next_index]):
                if _assignment_selects_toolchain(words[next_index]):
                    return True
                next_index += 1
        if next_index >= len(words):
            return False
        i = next_index
    return False


def _make_continues(line):
    backslashes = len(line) - len(line.rstrip("\\"))
    return backslashes % 2 == 1


def _strip_make_comment(line):
    for index, char in enumerate(line):
        if char != "#":
            continue
        backslashes = 0
        cursor = index - 1
        while cursor >= 0 and line[cursor] == "\\":
            backslashes += 1
            cursor -= 1
        if backslashes % 2 == 0:
            return line[:index]
    return line


def makefile_logical_lines(lines):
    pending = []
    start = None
    recipe = False
    for number, physical in lines:
        if start is None:
            start = number
            recipe = physical.startswith("\t")
        if _make_continues(physical):
            pending.append(physical[:-1])
            continue
        pending.append(physical)
        code = "".join(pending) if recipe else _strip_make_comment(" ".join(pending))
        yield start, code, recipe
        pending = []
        start = None
        recipe = False
    if pending:
        code = "".join(pending) if recipe else _strip_make_comment(" ".join(pending))
        yield start, code, recipe


def _make_function_calls(code, name):
    pattern = re.compile(rf"(?<!\$)\$\(\s*{re.escape(name)}\b")
    for match in pattern.finditer(code):
        depth = 1
        i = match.end()
        while i < len(code):
            if code[i] == "(":
                depth += 1
            elif code[i] == ")":
                depth -= 1
                if depth == 0:
                    yield code[match.end():i].strip()
                    break
            i += 1


def selector_in_command(code, powershell, makefile=False, recipe=False):
    if makefile:
        shell_bodies = list(_make_function_calls(code, "shell"))
        if any(selector_in_command(body, False) for body in shell_bodies):
            return True
        if not recipe and re.match(r"\s*\$\((?:info|warning)\s", code):
            # GNU Make diagnostics print literal text; only $(shell ...) executes.
            return False
        if not recipe and (TOOLCHAIN_PATH.search(code) or RUSTUP_ASSIGNMENT.search(code)):
            return True
    return any(_command_selects_toolchain(words) for _, words in ShellParser(powershell).feed([(1, code)]))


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
            for number, words in ShellParser(powershell).feed(record["lines"]):
                if _command_selects_toolchain(words):
                    yield number, " ".join(words)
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
            if path.name == "Makefile":
                found = ((number, code.strip()) for number, code, recipe in makefile_logical_lines(lines)
                         if selector_in_command(code, False, makefile=True, recipe=recipe))
            else:
                found = ((number, " ".join(words)) for number, words in ShellParser(powershell).feed(lines)
                         if _command_selects_toolchain(words))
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
