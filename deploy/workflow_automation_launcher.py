#!/usr/bin/python3
"""Trusted launcher for the Workflow Automation workload executor.

The launcher is the only component allowed to open the executor bearer.  It
opens and validates the credential while still privileged, removes unrelated
environment and file descriptors, drops the process identity to the configured
service account, and then execs the executor with the bearer on an inherited
descriptor.  The bearer is never read into user-space or passed through argv or
the environment.
"""

from __future__ import annotations

import argparse
import errno
import fcntl
import grp
import os
import pwd
import resource
import stat
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Mapping, Sequence

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

TOKEN_ENVIRONMENT = "KSHIFT_AUTOMATION_TOKEN_FD"
TOKEN_ENV_ALLOWLIST = (
    "KSHIFT_AUTOMATION_ENDPOINT",
    "KSHIFT_AUTOMATION_CA_PATH",
    "KSHIFT_AUTOMATION_TLS_DOMAIN",
)
SAFE_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"
MAX_TOKEN_BYTES = 8192
CREDENTIAL_DIRECTORY_MODE = 0o700
CREDENTIAL_FILE_MODE = 0o600


class LauncherError(RuntimeError):
    """A fail-closed launcher error with a path-free diagnostic code."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


@dataclass(frozen=True)
class LaunchConfig:
    credential_root: Path
    credential_file: Path
    service_user: str
    service_group: str
    executable: Path
    executor_args: tuple[str, ...]


@dataclass
class LaunchPlan:
    token_fd: int
    executable: str
    argv: tuple[str, ...]
    environment: dict[str, str]
    target_uid: int
    target_gid: int

    def close(self) -> None:
        if self.token_fd >= 0:
            try:
                os.close(self.token_fd)
            except OSError:
                pass
            self.token_fd = -1


def _absolute_path(value: str | Path) -> Path:
    path = Path(value)
    if not path.is_absolute() or ".." in path.parts:
        raise LauncherError("path_must_be_absolute_and_canonical")
    if os.path.normpath(os.fspath(path)) != os.fspath(path):
        raise LauncherError("path_must_be_canonical")
    return path


def _has_extended_acl(fd: int) -> bool:
    if sys.platform == "darwin":
        try:
            from acl import AclError, has_acl_fd
        except ImportError as error:
            raise LauncherError("acl_helper_unavailable") from error
        try:
            return has_acl_fd(fd)
        except AclError as error:
            raise LauncherError("acl_check_failed") from error
    if sys.platform.startswith("linux"):
        unsupported = {errno.ENODATA, errno.EOPNOTSUPP, getattr(errno, "ENOTSUP", errno.EOPNOTSUPP)}
        for attribute in ("system.posix_acl_access", "system.posix_acl_default"):
            try:
                os.getxattr(fd, attribute)
            except OSError as error:
                if error.errno in unsupported:
                    continue
                raise LauncherError("acl_check_failed") from error
            return True
        return False
    raise LauncherError("acl_check_unsupported")


def _open_canonical_directory(
    path: Path, *, expected_uid: int
) -> tuple[int, os.stat_result]:
    """Open every path component without following a symlink.

    All components must be root/service-owner safe: group/other writable
    directories and directories carrying extended ACLs are rejected.  The
    returned descriptor refers to the final directory component.
    """

    path = _absolute_path(path)
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC
    try:
        current = os.open("/", flags)
    except OSError as error:
        raise LauncherError("directory_open_failed") from error
    try:
        for component in path.parts[1:]:
            try:
                next_fd = os.open(component, flags | os.O_NOFOLLOW, dir_fd=current)
            except OSError as error:
                raise LauncherError("directory_open_failed") from error
            try:
                metadata = os.fstat(next_fd)
                if not stat.S_ISDIR(metadata.st_mode):
                    raise LauncherError("directory_not_directory")
                if metadata.st_uid not in {0, expected_uid}:
                    raise LauncherError("path_owner_invalid")
                if metadata.st_mode & 0o022 and not metadata.st_mode & stat.S_ISVTX:
                    raise LauncherError("path_group_or_other_writable")
                if _has_extended_acl(next_fd):
                    raise LauncherError("path_has_acl")
            except Exception:
                os.close(next_fd)
                raise
            os.close(current)
            current = next_fd
        return current, os.fstat(current)
    except Exception:
        os.close(current)
        raise


def _dup_to_nonstdio(fd: int) -> int:
    if fd >= 3:
        return fd
    try:
        duplicate = fcntl.fcntl(fd, fcntl.F_DUPFD_CLOEXEC, 3)
    except (AttributeError, OSError) as error:
        raise LauncherError("token_fd_allocation_failed") from error
    os.close(fd)
    return duplicate


def _open_credential(
    credential_root: Path,
    credential_file: Path,
    *,
    expected_uid: int = 0,
    expected_gid: int = 0,
) -> int:
    root = _absolute_path(credential_root)
    file_path = _absolute_path(credential_file)
    if file_path.parent != root:
        raise LauncherError("credential_must_be_direct_child_of_root")
    if not file_path.name or file_path.name in {".", ".."}:
        raise LauncherError("credential_filename_invalid")

    root_fd, root_metadata = _open_canonical_directory(root, expected_uid=expected_uid)
    file_fd = -1
    try:
        if root_metadata.st_uid != expected_uid or root_metadata.st_gid != expected_gid:
            raise LauncherError("credential_parent_owner_invalid")
        if stat.S_IMODE(root_metadata.st_mode) != CREDENTIAL_DIRECTORY_MODE:
            raise LauncherError("credential_parent_mode_invalid")
        try:
            file_fd = os.open(
                file_path.name,
                os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC,
                dir_fd=root_fd,
            )
        except OSError as error:
            raise LauncherError("credential_open_failed") from error
        metadata = os.fstat(file_fd)
        if not stat.S_ISREG(metadata.st_mode):
            raise LauncherError("credential_not_regular_file")
        if metadata.st_uid != expected_uid or metadata.st_gid != expected_gid:
            raise LauncherError("credential_owner_invalid")
        if stat.S_IMODE(metadata.st_mode) != CREDENTIAL_FILE_MODE:
            raise LauncherError("credential_mode_invalid")
        if metadata.st_nlink != 1:
            raise LauncherError("credential_hardlink_invalid")
        if not 1 <= metadata.st_size <= MAX_TOKEN_BYTES:
            raise LauncherError("credential_size_invalid")
        if _has_extended_acl(file_fd):
            raise LauncherError("credential_has_acl")
        file_fd = _dup_to_nonstdio(file_fd)
        os.set_inheritable(file_fd, True)
        return file_fd
    except Exception:
        if file_fd >= 0:
            os.close(file_fd)
        raise
    finally:
        os.close(root_fd)


def _validate_executable(
    executable: Path,
    *,
    expected_uid: int = 0,
    expected_gid: int = 0,
) -> None:
    executable = _absolute_path(executable)
    parent = _absolute_path(executable.parent)
    parent_fd, parent_metadata = _open_canonical_directory(parent, expected_uid=expected_uid)
    executable_fd = -1
    try:
        if parent_metadata.st_uid != expected_uid or parent_metadata.st_gid != expected_gid:
            raise LauncherError("executable_parent_owner_invalid")
        try:
            executable_fd = os.open(
                executable.name,
                os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC,
                dir_fd=parent_fd,
            )
        except OSError as error:
            raise LauncherError("executable_open_failed") from error
        metadata = os.fstat(executable_fd)
        if not stat.S_ISREG(metadata.st_mode):
            raise LauncherError("executable_not_regular_file")
        if metadata.st_uid != expected_uid or metadata.st_gid != expected_gid:
            raise LauncherError("executable_owner_invalid")
        if metadata.st_mode & 0o022:
            raise LauncherError("executable_group_or_other_writable")
        if metadata.st_mode & 0o100 == 0:
            raise LauncherError("executable_not_executable")
        if _has_extended_acl(executable_fd):
            raise LauncherError("executable_has_acl")
    finally:
        if executable_fd >= 0:
            os.close(executable_fd)
        os.close(parent_fd)


def _resolve_identity(service_user: str, service_group: str) -> tuple[int, int]:
    try:
        user = pwd.getpwnam(service_user)
    except KeyError as error:
        raise LauncherError("service_user_not_found") from error
    try:
        group = grp.getgrnam(service_group)
    except KeyError as error:
        raise LauncherError("service_group_not_found") from error
    if user.pw_uid == 0 or group.gr_gid == 0:
        raise LauncherError("service_identity_must_not_be_root")
    if user.pw_gid != group.gr_gid:
        raise LauncherError("service_group_must_be_primary_group")
    return user.pw_uid, group.gr_gid


def _clean_environment(source: Mapping[str, str], token_fd: int) -> dict[str, str]:
    environment = {"PATH": SAFE_PATH}
    for name in TOKEN_ENV_ALLOWLIST:
        value = source.get(name)
        if value:
            environment[name] = value
    if not environment.get("KSHIFT_AUTOMATION_ENDPOINT"):
        raise LauncherError("automation_endpoint_missing")
    if not environment.get("KSHIFT_AUTOMATION_CA_PATH"):
        raise LauncherError("automation_ca_path_missing")
    environment[TOKEN_ENVIRONMENT] = str(token_fd)
    return environment


def _executor_arguments(arguments: Sequence[str]) -> tuple[str, ...]:
    if not arguments or arguments[0] not in {"prepare", "execute", "recover"}:
        raise LauncherError("executor_operation_invalid")
    return tuple(arguments)


def prepare_launch(
    config: LaunchConfig,
    source_environment: Mapping[str, str],
    *,
    expected_uid: int = 0,
    expected_gid: int = 0,
) -> LaunchPlan:
    target_uid, target_gid = _resolve_identity(config.service_user, config.service_group)
    _validate_executable(config.executable, expected_uid=expected_uid, expected_gid=expected_gid)
    token_fd = _open_credential(
        config.credential_root,
        config.credential_file,
        expected_uid=expected_uid,
        expected_gid=expected_gid,
    )
    try:
        environment = _clean_environment(source_environment, token_fd)
        arguments = _executor_arguments(config.executor_args)
        return LaunchPlan(
            token_fd=token_fd,
            executable=os.fspath(config.executable),
            argv=(os.fspath(config.executable), *arguments),
            environment=environment,
            target_uid=target_uid,
            target_gid=target_gid,
        )
    except Exception:
        os.close(token_fd)
        raise


def _close_unrelated_fds(token_fd: int) -> None:
    keep = {0, 1, 2, token_fd}
    descriptors: set[int] = set()
    for listing in ("/dev/fd", "/proc/self/fd"):
        try:
            for entry in os.listdir(listing):
                try:
                    descriptor = int(entry)
                except ValueError:
                    continue
                if descriptor >= 0:
                    descriptors.add(descriptor)
            break
        except OSError:
            continue
    if descriptors:
        for descriptor in descriptors - keep:
            try:
                os.close(descriptor)
            except OSError:
                pass
    else:
        try:
            soft_limit, hard_limit = resource.getrlimit(resource.RLIMIT_NOFILE)
            limit = hard_limit if hard_limit != resource.RLIM_INFINITY else soft_limit
            if limit == resource.RLIM_INFINITY or limit > 1_048_576:
                raise LauncherError("fd_limit_unbounded")
            os.closerange(3, token_fd)
            os.closerange(token_fd + 1, int(limit))
        except (OSError, ValueError) as error:
            raise LauncherError("fd_cleanup_failed") from error
    os.set_inheritable(token_fd, True)


def drop_privileges(target_uid: int, target_gid: int) -> None:
    try:
        os.setgroups([])
        os.setgid(target_gid)
        os.setuid(target_uid)
        os.umask(0o077)
        if (
            os.getuid() != target_uid
            or os.geteuid() != target_uid
            or os.getgid() != target_gid
            or os.getegid() != target_gid
            or os.getgroups() != []
        ):
            raise LauncherError("privilege_drop_verification_failed")
    except LauncherError:
        raise
    except OSError as error:
        raise LauncherError("privilege_drop_failed") from error


def execute_plan(
    plan: LaunchPlan,
    *,
    drop_privileges_fn: Callable[[int, int], None] = drop_privileges,
    execve_fn: Callable[[str, list[str], Mapping[str, str]], object] = os.execve,
) -> None:
    try:
        _close_unrelated_fds(plan.token_fd)
        os.chdir("/")
        drop_privileges_fn(plan.target_uid, plan.target_gid)
        execve_fn(plan.executable, list(plan.argv), plan.environment)
    except LauncherError:
        raise
    except OSError as error:
        raise LauncherError("exec_failed") from error
    finally:
        plan.close()
    raise LauncherError("exec_returned_without_replacement")


def parse_args(argv: Sequence[str]) -> LaunchConfig:
    try:
        separator = argv.index("--")
    except ValueError as error:
        raise LauncherError("executor_separator_missing") from error
    launcher_arguments = list(argv[:separator])
    executor_arguments = tuple(argv[separator + 1 :])
    parser = argparse.ArgumentParser(
        prog="workflow-automation-launcher",
        description="Validate and launch the Workflow Automation executor",
        allow_abbrev=False,
    )
    parser.add_argument("--credential-root", required=True)
    parser.add_argument("--credential-file", required=True)
    parser.add_argument("--service-user", required=True)
    parser.add_argument("--service-group", required=True)
    parser.add_argument("--executable", required=True)
    parsed = parser.parse_args(launcher_arguments)
    return LaunchConfig(
        credential_root=Path(parsed.credential_root),
        credential_file=Path(parsed.credential_file),
        service_user=parsed.service_user,
        service_group=parsed.service_group,
        executable=Path(parsed.executable),
        executor_args=_executor_arguments(executor_arguments),
    )


def main(argv: Sequence[str] | None = None) -> int:
    try:
        if os.geteuid() != 0:
            raise LauncherError("root_required")
        config = parse_args(tuple(sys.argv[1:] if argv is None else argv))
        plan = prepare_launch(config, os.environ)
        execute_plan(plan)
    except LauncherError as error:
        print(f"workflow-automation-launcher: {error.code}", file=sys.stderr)
        return 2
    except Exception:
        # Never render argv, environment values, paths, or exception text: any
        # of those may be operator-controlled and could expose credential data.
        print("workflow-automation-launcher: internal_error", file=sys.stderr)
        return 1
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
