#!/usr/bin/env python3
"""Restore a failed Kshift installation transaction without follow-up surprises."""

from __future__ import annotations

import argparse
import os
import shutil
import stat
import subprocess
import sys
from pathlib import Path


class RecoveryError(RuntimeError):
    pass


def _safe_remove(path: Path) -> None:
    if not os.path.lexists(path):
        return
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path)
    else:
        path.unlink()


def _restore_copy(source: Path, destination: Path) -> None:
    source_metadata = os.lstat(source)
    if not stat.S_ISREG(source_metadata.st_mode):
        raise RecoveryError(f"backup is not a regular file: {source}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_name(destination.name + ".restore")
    _safe_remove(temporary)
    shutil.copy2(source, temporary, follow_symlinks=False)
    os.chown(temporary, source_metadata.st_uid, source_metadata.st_gid)
    os.chmod(temporary, stat.S_IMODE(source_metadata.st_mode))
    os.replace(temporary, destination)


def _restore_current(home: Path, old_current: str) -> None:
    current = home / "current"
    if old_current:
        temporary = home / "current.restore"
        _safe_remove(temporary)
        os.symlink(old_current, temporary)
        os.replace(temporary, current)
    else:
        _safe_remove(current)


def _safe_target_remove(target: Path, home: Path) -> None:
    target_abs = target.resolve(strict=False)
    home_abs = home.resolve(strict=False)
    if os.path.commonpath([str(target_abs), str(home_abs)]) != str(home_abs):
        raise RecoveryError(f"target escapes install home: {target}")
    if target.name == "" or target.parent.name != "versions":
        raise RecoveryError(f"target is not a version directory: {target}")
    _safe_remove(target)


def _launchctl(launchctl: Path, *arguments: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(launchctl), *arguments],
        text=True,
        capture_output=True,
        check=False,
    )


def restore(args: argparse.Namespace) -> int:
    failures: list[str] = []
    home = Path(args.home)
    plist_root = Path(args.plist_root)
    old_plist_dir = Path(args.old_plist_dir)
    state = {item for item in args.state.split(",") if item}

    def attempt(action: str, function) -> None:
        try:
            function()
        except Exception as error:  # preserve every recovery failure for diagnostics
            message = f"{action}: {error}"
            failures.append(message)
            print(f"partial-install recovery failed: {message}", file=sys.stderr)

    if "services_bootstrapped" in state:
        for label in args.label:
            def bootout_label(label=label) -> None:
                current = _launchctl(Path(args.launchctl), "print", f"system/{label}")
                if current.returncode != 0:
                    message = (current.stdout + current.stderr).lower()
                    if "could not find service" in message:
                        return
                    raise RecoveryError(
                        (current.stdout + current.stderr).strip()
                        or f"launchctl print exit {current.returncode}"
                    )
                result = _launchctl(Path(args.launchctl), "bootout", f"system/{label}")
                if result.returncode != 0:
                    raise RecoveryError(
                        result.stdout.strip()
                        or result.stderr.strip()
                        or f"exit {result.returncode}"
                    )

            attempt(f"bootout {label}", bootout_label)

    if "newsyslog_installed" in state:
        def restore_newsyslog() -> None:
            old = Path(args.old_newsyslog)
            destination = Path(args.newsyslog)
            if old.is_file():
                _restore_copy(old, destination)
            else:
                _safe_remove(destination)

        attempt("restore newsyslog", restore_newsyslog)

    if "plists_installed" in state:
        for label in args.label:
            old = old_plist_dir / f"{label}.plist"
            destination = plist_root / f"{label}.plist"

            def restore_plist(old=old, destination=destination) -> None:
                if old.is_file():
                    _restore_copy(old, destination)
                else:
                    _safe_remove(destination)

            attempt(f"restore plist {label}", restore_plist)

    if "current_changed" in state:
        attempt(
            "restore current symlink",
            lambda: _restore_current(home, args.old_current),
        )

    if "env_installed" in state:
        def restore_env() -> None:
            old = Path(args.old_env)
            if old.is_file():
                _restore_copy(old, home / "etc/kshift.env")
            else:
                _safe_remove(home / "etc/kshift.env")

        attempt("restore environment file", restore_env)

    def restore_age() -> None:
        old = Path(args.old_age)
        destination = home / "etc/age-recipient.txt"
        if old.is_file():
            _restore_copy(old, destination)
        elif args.new_age_provided:
            _safe_remove(destination)

    attempt("restore age recipient", restore_age)
    attempt("remove new version", lambda: _safe_target_remove(Path(args.target), home))

    if "services_bootstrapped" in state:
        for label in args.label:
            old = old_plist_dir / f"{label}.plist"
            if not old.is_file():
                continue
            destination = plist_root / f"{label}.plist"
            def bootstrap_label(label=label, destination=destination) -> None:
                result = _launchctl(
                    Path(args.launchctl), "bootstrap", "system", str(destination)
                )
                if result.returncode != 0:
                    raise RecoveryError(
                        result.stdout.strip()
                        or result.stderr.strip()
                        or f"exit {result.returncode}"
                    )

            attempt(f"bootstrap restored {label}", bootstrap_label)

    if failures:
        print(
            f"partial-install recovery FAILED ({len(failures)} action(s)); "
            f"original_exit_status={args.original_exit_status}",
            file=sys.stderr,
        )
        return 70
    print(
        f"partial-install recovery completed; original_exit_status={args.original_exit_status}",
        file=sys.stderr,
    )
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="transaction.py")
    subparsers = parser.add_subparsers(dest="command", required=True)
    restore_parser = subparsers.add_parser("restore")
    restore_parser.add_argument("--home", required=True)
    restore_parser.add_argument("--plist-root", required=True)
    restore_parser.add_argument("--label", action="append", required=True)
    restore_parser.add_argument("--old-plist-dir", required=True)
    restore_parser.add_argument("--old-current", default="")
    restore_parser.add_argument("--old-env", default="")
    restore_parser.add_argument("--old-age", default="")
    restore_parser.add_argument("--old-newsyslog", default="")
    restore_parser.add_argument(
        "--newsyslog",
        default="/etc/newsyslog.d/com.wyz541.kshift.conf",
    )
    restore_parser.add_argument("--target", required=True)
    restore_parser.add_argument("--new-age-provided", action="store_true")
    restore_parser.add_argument("--launchctl", default="/bin/launchctl")
    restore_parser.add_argument("--state", default="")
    restore_parser.add_argument("--original-exit-status", type=int, required=True)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.command == "restore":
        return restore(args)
    print(f"transaction.py: unsupported command: {args.command}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
