#!/usr/bin/env python3
"""Render deployment templates without shell interpolation."""

from __future__ import annotations

import argparse
import os
import plistlib
import re
import sys
from pathlib import Path
from typing import Any


PLACEHOLDER_PATTERN = re.compile(r"__KSHIFT_[A-Z0-9_]+__")


class RenderError(ValueError):
    pass


def _replace(value: Any, replacements: dict[str, str]) -> Any:
    if isinstance(value, str):
        for placeholder, replacement in replacements.items():
            value = value.replace(placeholder, replacement)
        return value
    if isinstance(value, list):
        return [_replace(item, replacements) for item in value]
    if isinstance(value, dict):
        return {key: _replace(item, replacements) for key, item in value.items()}
    return value


def _assert_rendered(value: Any, source: Path) -> None:
    if isinstance(value, str):
        match = PLACEHOLDER_PATTERN.search(value)
        if match:
            raise RenderError(f"{source.name} contains unresolved placeholder {match.group(0)}")
    elif isinstance(value, list):
        for item in value:
            _assert_rendered(item, source)
    elif isinstance(value, dict):
        for item in value.values():
            _assert_rendered(item, source)


def _remove_option(arguments: list[str], option: str) -> None:
    try:
        index = arguments.index(option)
    except ValueError:
        return
    del arguments[index : index + 2]


def render_plists(
    *,
    template_directory: Path,
    output_directory: Path,
    replacements: dict[str, str],
    allow_unencrypted_backup: bool,
) -> list[Path]:
    output_directory.mkdir(parents=True, exist_ok=True)
    rendered_paths: list[Path] = []
    for template in sorted(template_directory.glob("*.plist.template")):
        with template.open("rb") as handle:
            payload = plistlib.load(handle)
        payload = _replace(payload, replacements)
        if allow_unencrypted_backup and template.name.startswith(
            "com.wyz541.kshift.backup-"
        ):
            arguments = payload.get("ProgramArguments")
            if not isinstance(arguments, list):
                raise RenderError(f"{template.name} has no ProgramArguments array")
            _remove_option(arguments, "--age-recipient-file")
            if "--allow-unencrypted" not in arguments:
                arguments.append("--allow-unencrypted")
        _assert_rendered(payload, template)
        destination = output_directory / template.name.removesuffix(".template")
        with destination.open("wb") as handle:
            plistlib.dump(payload, handle, fmt=plistlib.FMT_XML, sort_keys=False)
        destination.chmod(0o644)
        rendered_paths.append(destination)
    if not rendered_paths:
        raise RenderError("no plist templates were found")
    return rendered_paths


def render_newsyslog(
    *, template: Path, output: Path, service_user: str, service_group: str
) -> Path:
    text = template.read_text(encoding="utf-8")
    text = text.replace("__KSHIFT_SERVICE_USER__", service_user)
    text = text.replace("__KSHIFT_SERVICE_GROUP__", service_group)
    match = PLACEHOLDER_PATTERN.search(text)
    if match:
        raise RenderError(f"newsyslog template contains unresolved placeholder {match.group(0)}")

    entries = [
        line.split()
        for line in text.splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    ]
    if len(entries) != 1 or len(entries[0]) != 7:
        raise RenderError("newsyslog config must contain exactly one seven-field entry")
    filename, owner, mode, count, size, when, flags = entries[0]
    expected_owner = f"{service_user}:{service_group}"
    required_flags = {"G", "J", "N"}
    if filename != "/Library/Logs/Kshift/*.log":
        raise RenderError("newsyslog filename must target the Kshift log glob")
    if owner != expected_owner:
        raise RenderError(f"newsyslog owner must be {expected_owner}")
    if mode != "640" or count != "14" or size != "10240" or when != "*":
        raise RenderError("newsyslog mode/count/size/when do not match the deployment contract")
    if not required_flags.issubset(set(flags)):
        raise RenderError("newsyslog flags must include G, J and N")
    if set(flags) - required_flags:
        raise RenderError("newsyslog flags contain unsupported values")

    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(text, encoding="utf-8")
    output.chmod(0o644)
    return output


def _add_replacements(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--home", required=True)
    parser.add_argument("--log-dir", required=True)
    parser.add_argument("--backup-dir", required=True)
    parser.add_argument("--service-user", required=True)
    parser.add_argument("--service-group", required=True)
    parser.add_argument("--age-recipient-file", default="")
    parser.add_argument("--source-commit", required=True)
    parser.add_argument("--minimum-free-gib", required=True)


def _replacements(args: argparse.Namespace) -> dict[str, str]:
    return {
        "__KSHIFT_HOME__": args.home,
        "__KSHIFT_LOG_DIR__": args.log_dir,
        "__KSHIFT_BACKUP_DIR__": args.backup_dir,
        "__KSHIFT_DATA_DIR__": args.home,
        "__KSHIFT_SERVICE_USER__": args.service_user,
        "__KSHIFT_SERVICE_GROUP__": args.service_group,
        "__KSHIFT_AGE_RECIPIENT_FILE__": args.age_recipient_file,
        "__KSHIFT_SOURCE_COMMIT__": args.source_commit,
        "__KSHIFT_MIN_FREE_GIB__": args.minimum_free_gib,
    }


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="render_config.py")
    subparsers = parser.add_subparsers(dest="command", required=True)

    plists = subparsers.add_parser("plists")
    plists.add_argument("--template-dir", type=Path, required=True)
    plists.add_argument("--output-dir", type=Path, required=True)
    plists.add_argument("--allow-unencrypted-backup", action="store_true")
    _add_replacements(plists)

    newsyslog = subparsers.add_parser("newsyslog")
    newsyslog.add_argument("--template", type=Path, required=True)
    newsyslog.add_argument("--output", type=Path, required=True)
    newsyslog.add_argument("--service-user", required=True)
    newsyslog.add_argument("--service-group", required=True)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        if args.command == "plists":
            paths = render_plists(
                template_directory=args.template_dir,
                output_directory=args.output_dir,
                replacements=_replacements(args),
                allow_unencrypted_backup=args.allow_unencrypted_backup,
            )
            for path in paths:
                print(path)
        elif args.command == "newsyslog":
            print(
                render_newsyslog(
                    template=args.template,
                    output=args.output,
                    service_user=args.service_user,
                    service_group=args.service_group,
                )
            )
        else:
            raise RenderError(f"unsupported command: {args.command}")
    except (OSError, plistlib.InvalidFileException, RenderError) as error:
        print(f"render_config.py: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
