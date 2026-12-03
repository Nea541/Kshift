#!/usr/bin/env python3
"""Create protected launchd log files without following symlinks."""

from __future__ import annotations

import argparse
import grp
import os
import pwd
import stat
import sys
from pathlib import Path

from acl import AclError, clear_acl_fd, has_acl_fd


LOG_NAMES = (
    "server.log",
    "server.error.log",
    "backup-4h.log",
    "backup-4h.error.log",
    "backup-weekly.log",
    "backup-weekly.error.log",
    "backup-monthly.log",
    "backup-monthly.error.log",
    "health.log",
    "health.error.log",
)


class LogPreparationError(RuntimeError):
    pass


def prepare_logs(
    directory: Path,
    owner_name: str,
    group_name: str,
    require_root_owner: bool,
) -> None:
    try:
        owner = pwd.getpwnam(owner_name)
        group = grp.getgrnam(group_name)
    except KeyError as error:
        raise LogPreparationError(f"unknown service owner or group: {error}") from error
    try:
        directory_fd = os.open(
            directory,
            os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC,
        )
    except OSError as error:
        raise LogPreparationError(f"cannot safely open log directory: {directory}") from error
    try:
        metadata = os.fstat(directory_fd)
        if not stat.S_ISDIR(metadata.st_mode):
            raise LogPreparationError("log directory must be a directory")
        if metadata.st_mode & 0o022:
            raise LogPreparationError("log directory must not be group/other writable")
        if require_root_owner and metadata.st_uid != 0:
            raise LogPreparationError("log directory must be root-owned")
        try:
            clear_acl_fd(directory_fd)
        except AclError as error:
            raise LogPreparationError("cannot remove ACL from log directory") from error
        if has_acl_fd(directory_fd):
            raise LogPreparationError("log directory still has an ACL")
        for name in LOG_NAMES:
            try:
                descriptor = os.open(
                    name,
                    os.O_RDWR
                    | os.O_CREAT
                    | os.O_NOFOLLOW
                    | os.O_CLOEXEC,
                    0o640,
                    dir_fd=directory_fd,
                )
            except OSError as error:
                raise LogPreparationError(f"cannot safely open log file: {name}") from error
            try:
                file_metadata = os.fstat(descriptor)
                if not stat.S_ISREG(file_metadata.st_mode):
                    raise LogPreparationError(f"log path is not a regular file: {name}")
                try:
                    clear_acl_fd(descriptor)
                except AclError as error:
                    raise LogPreparationError(f"cannot remove ACL from log file: {name}") from error
                os.fchmod(descriptor, 0o640)
                os.fchown(descriptor, owner.pw_uid, group.gr_gid)
                if has_acl_fd(descriptor):
                    raise LogPreparationError(f"log file still has an ACL: {name}")
                os.fsync(descriptor)
            finally:
                os.close(descriptor)
    finally:
        os.close(directory_fd)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="log_files.py")
    subparsers = parser.add_subparsers(dest="command", required=True)
    prepare = subparsers.add_parser("prepare")
    prepare.add_argument("--directory", type=Path, required=True)
    prepare.add_argument("--owner", required=True)
    prepare.add_argument("--group", required=True)
    prepare.add_argument("--require-root-owner", action="store_true")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        if args.command == "prepare":
            prepare_logs(
                args.directory,
                args.owner,
                args.group,
                args.require_root_owner,
            )
        else:
            raise LogPreparationError(f"unsupported command: {args.command}")
    except LogPreparationError as error:
        print(f"log_files.py: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
