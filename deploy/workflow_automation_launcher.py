#!/usr/bin/python3 -I
"""Trusted launcher for the Workflow Automation workload executor.

The launcher is the only component allowed to open the executor bearer. It
opens and validates the credential while still privileged, removes unrelated
environment and file descriptors, drops the process identity to the configured
service account, enables Linux no-new-privileges, and then execs the executor
with the bearer on an inherited descriptor. The bearer is never read into
user-space or passed through argv or the environment.
"""

from __future__ import annotations

import argparse
import ctypes
import errno
import fcntl
import grp
import importlib.util
import os
import pwd
import resource
import shlex
import stat
import sys
import urllib.parse
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Mapping, Sequence


TOKEN_ENVIRONMENT = "KSHIFT_AUTOMATION_TOKEN_FD"
TOKEN_ENV_ALLOWLIST = (
    "KSHIFT_AUTOMATION_ENDPOINT",
    "KSHIFT_AUTOMATION_CA_PATH",
    "KSHIFT_AUTOMATION_TLS_DOMAIN",
)
SAFE_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"
MAX_TOKEN_BYTES = 8192
MAX_ENVIRONMENT_FILE_BYTES = 16 * 1024
CREDENTIAL_DIRECTORY_MODE = 0o700
CREDENTIAL_FILE_MODE = 0o600
TRUSTED_DIRECTORY_MODE = 0o755
LAUNCHER_FILE_MODE = 0o755
ACL_HELPER_FILE_MODE = 0o644
ENVIRONMENT_FILE_MODE = 0o600
CA_FILE_MODE = 0o644
ACL_HELPER_NAME = "acl.py"
LAUNCHER_NAME = "workflow-automation-launcher"

_ACL_MODULE: object | None = None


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
    environment_file: Path | None = None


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


def _bootstrap_macos_has_acl(fd: int) -> bool:
    libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
    libc.acl_get_fd.argtypes = [ctypes.c_int]
    libc.acl_get_fd.restype = ctypes.c_void_p
    libc.acl_get_entry.argtypes = [
        ctypes.c_void_p,
        ctypes.c_int,
        ctypes.POINTER(ctypes.c_void_p),
    ]
    libc.acl_get_entry.restype = ctypes.c_int
    libc.acl_free.argtypes = [ctypes.c_void_p]
    libc.acl_free.restype = ctypes.c_int
    acl = libc.acl_get_fd(fd)
    if not acl:
        error = ctypes.get_errno()
        if error in {errno.ENOENT, errno.EOPNOTSUPP}:
            return False
        raise LauncherError("acl_check_failed")
    try:
        entry = ctypes.c_void_p()
        ctypes.set_errno(0)
        if libc.acl_get_entry(acl, 0, ctypes.byref(entry)) == 0:
            return True
        error = ctypes.get_errno()
        if error in {0, errno.EINVAL}:
            return False
        raise LauncherError("acl_check_failed")
    finally:
        libc.acl_free(acl)


def _linux_has_acl(fd: int) -> bool:
    unsupported = {
        errno.ENODATA,
        errno.EOPNOTSUPP,
        getattr(errno, "ENOTSUP", errno.EOPNOTSUPP),
    }
    for attribute in ("system.posix_acl_access", "system.posix_acl_default"):
        try:
            os.getxattr(fd, attribute)
        except OSError as error:
            if error.errno in unsupported:
                continue
            raise LauncherError("acl_check_failed") from error
        return True
    return False


def _has_extended_acl(fd: int) -> bool:
    if sys.platform == "darwin":
        if _ACL_MODULE is not None:
            try:
                return bool(_ACL_MODULE.has_acl_fd(fd))  # type: ignore[attr-defined]
            except Exception as error:
                raise LauncherError("acl_check_failed") from error
        return _bootstrap_macos_has_acl(fd)
    if sys.platform.startswith("linux"):
        return _linux_has_acl(fd)
    raise LauncherError("acl_check_unsupported")


def _has_linux_file_capabilities(fd: int) -> bool:
    if not sys.platform.startswith("linux"):
        return False
    try:
        os.getxattr(fd, "security.capability")
    except OSError as error:
        if error.errno in {
            errno.ENODATA,
            errno.EOPNOTSUPP,
            getattr(errno, "ENOTSUP", errno.EOPNOTSUPP),
        }:
            return False
        raise LauncherError("file_capability_check_failed") from error
    return True


def _open_canonical_directory(
    path: Path, *, expected_uid: int
) -> tuple[int, os.stat_result]:
    """Open every path component without following a symlink.

    Every component must be owned by root or the expected test/service owner.
    Group/other-writable directories are rejected unless they are sticky, and
    extended ACLs are rejected. The returned descriptor refers to the final
    directory component.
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


def _validate_descriptor(
    fd: int,
    *,
    expected_uid: int,
    expected_gid: int,
    exact_mode: int | None,
    reject_setid: bool,
    reject_file_capabilities: bool,
) -> os.stat_result:
    metadata = os.fstat(fd)
    if not stat.S_ISREG(metadata.st_mode):
        raise LauncherError("file_not_regular")
    if metadata.st_uid != expected_uid or metadata.st_gid != expected_gid:
        raise LauncherError("file_owner_invalid")
    if metadata.st_nlink != 1:
        raise LauncherError("file_hardlink_invalid")
    if reject_setid and metadata.st_mode & 0o6000:
        raise LauncherError("file_setid_forbidden")
    if exact_mode is not None:
        if stat.S_IMODE(metadata.st_mode) != exact_mode:
            raise LauncherError("file_mode_invalid")
    elif metadata.st_mode & 0o022:
        raise LauncherError("file_group_or_other_writable")
    if reject_file_capabilities and _has_linux_file_capabilities(fd):
        raise LauncherError("file_capabilities_forbidden")
    if _has_extended_acl(fd):
        raise LauncherError("file_has_acl")
    return metadata


def _open_validated_file(
    path: Path,
    *,
    expected_uid: int,
    expected_gid: int,
    exact_mode: int | None,
    parent_exact_mode: int | None = None,
    reject_setid: bool = True,
    reject_file_capabilities: bool = True,
) -> tuple[int, os.stat_result]:
    path = _absolute_path(path)
    parent_fd, parent_metadata = _open_canonical_directory(
        path.parent, expected_uid=expected_uid
    )
    file_fd = -1
    try:
        if parent_metadata.st_uid != expected_uid or parent_metadata.st_gid != expected_gid:
            raise LauncherError("parent_owner_invalid")
        if parent_exact_mode is not None and stat.S_IMODE(parent_metadata.st_mode) != parent_exact_mode:
            raise LauncherError("parent_mode_invalid")
        try:
            file_fd = os.open(
                path.name,
                os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC,
                dir_fd=parent_fd,
            )
        except OSError as error:
            raise LauncherError("file_open_failed") from error
        metadata = _validate_descriptor(
            file_fd,
            expected_uid=expected_uid,
            expected_gid=expected_gid,
            exact_mode=exact_mode,
            reject_setid=reject_setid,
            reject_file_capabilities=reject_file_capabilities,
        )
        return file_fd, metadata
    except Exception:
        if file_fd >= 0:
            os.close(file_fd)
        raise
    finally:
        os.close(parent_fd)


def _load_acl_helper(path: Path) -> object:
    try:
        spec = importlib.util.spec_from_file_location("kshift_trusted_acl", path)
        if spec is None or spec.loader is None:
            raise LauncherError("acl_helper_load_failed")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        if not callable(getattr(module, "has_acl_fd", None)):
            raise LauncherError("acl_helper_invalid")
        return module
    except LauncherError:
        raise
    except Exception as error:
        raise LauncherError("acl_helper_load_failed") from error


def validate_python_isolation() -> None:
    if not getattr(sys.flags, "isolated", 0):
        raise LauncherError("isolated_python_required")


def validate_trusted_bundle(
    launcher_path: Path,
    *,
    expected_uid: int = 0,
    expected_gid: int = 0,
    expected_launcher_name: str = LAUNCHER_NAME,
) -> object:
    launcher_path = _absolute_path(launcher_path)
    if launcher_path.name != expected_launcher_name:
        raise LauncherError("launcher_filename_invalid")
    trusted_dir = launcher_path.parent
    directory_fd, directory_metadata = _open_canonical_directory(
        trusted_dir, expected_uid=expected_uid
    )
    try:
        if directory_metadata.st_uid != expected_uid or directory_metadata.st_gid != expected_gid:
            raise LauncherError("trusted_directory_owner_invalid")
        if stat.S_IMODE(directory_metadata.st_mode) != TRUSTED_DIRECTORY_MODE:
            raise LauncherError("trusted_directory_mode_invalid")
    finally:
        os.close(directory_fd)

    launcher_fd, _ = _open_validated_file(
        launcher_path,
        expected_uid=expected_uid,
        expected_gid=expected_gid,
        exact_mode=LAUNCHER_FILE_MODE,
    )
    os.close(launcher_fd)

    acl_path = trusted_dir / ACL_HELPER_NAME
    acl_fd, _ = _open_validated_file(
        acl_path,
        expected_uid=expected_uid,
        expected_gid=expected_gid,
        exact_mode=ACL_HELPER_FILE_MODE,
    )
    os.close(acl_fd)
    return _load_acl_helper(acl_path)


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

    file_fd, metadata = _open_validated_file(
        file_path,
        expected_uid=expected_uid,
        expected_gid=expected_gid,
        exact_mode=CREDENTIAL_FILE_MODE,
        parent_exact_mode=CREDENTIAL_DIRECTORY_MODE,
    )
    try:
        if not 1 <= metadata.st_size <= MAX_TOKEN_BYTES:
            raise LauncherError("credential_size_invalid")
        file_fd = _dup_to_nonstdio(file_fd)
        os.set_inheritable(file_fd, True)
        return file_fd
    except Exception:
        if file_fd >= 0:
            os.close(file_fd)
        raise


def _validate_executable(
    executable: Path,
    *,
    expected_uid: int = 0,
    expected_gid: int = 0,
) -> None:
    executable_fd, metadata = _open_validated_file(
        executable,
        expected_uid=expected_uid,
        expected_gid=expected_gid,
        exact_mode=None,
    )
    try:
        if metadata.st_mode & 0o100 == 0:
            raise LauncherError("executable_not_executable")
    finally:
        os.close(executable_fd)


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


def _validate_endpoint(value: str) -> None:
    if not value or value != value.strip() or any(character.isspace() for character in value):
        raise LauncherError("automation_endpoint_invalid")
    try:
        parsed = urllib.parse.urlsplit(value)
        port = parsed.port
    except ValueError as error:
        raise LauncherError("automation_endpoint_invalid") from error
    if (
        parsed.scheme != "https"
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
        or parsed.query
        or parsed.fragment
        or parsed.path not in {"", "/"}
        or (port is not None and not 1 <= port <= 65535)
    ):
        raise LauncherError("automation_endpoint_invalid")


def _validate_tls_domain(value: str) -> None:
    if not value or len(value) > 253:
        raise LauncherError("automation_tls_domain_invalid")
    if value.startswith(".") or value.endswith(".") or ".." in value:
        raise LauncherError("automation_tls_domain_invalid")
    if any(not (character.isascii() and (character.isalnum() or character in ".-")) for character in value):
        raise LauncherError("automation_tls_domain_invalid")
    if any(label.startswith("-") or label.endswith("-") for label in value.split(".")):
        raise LauncherError("automation_tls_domain_invalid")


def _validate_ca_file(
    path: Path,
    *,
    expected_uid: int,
    expected_gid: int,
) -> None:
    ca_fd, metadata = _open_validated_file(
        path,
        expected_uid=expected_uid,
        expected_gid=expected_gid,
        exact_mode=CA_FILE_MODE,
        reject_setid=False,
        reject_file_capabilities=False,
    )
    try:
        if metadata.st_mode & 0o004 == 0:
            raise LauncherError("automation_ca_not_readable")
    finally:
        os.close(ca_fd)


def _read_environment_file(
    path: Path,
    *,
    expected_uid: int,
    expected_gid: int,
) -> dict[str, str]:
    environment_fd, metadata = _open_validated_file(
        path,
        expected_uid=expected_uid,
        expected_gid=expected_gid,
        exact_mode=ENVIRONMENT_FILE_MODE,
    )
    try:
        if metadata.st_size > MAX_ENVIRONMENT_FILE_BYTES:
            raise LauncherError("automation_environment_file_too_large")
        with os.fdopen(environment_fd, "rb", closefd=True) as handle:
            environment_fd = -1
            raw = handle.read(MAX_ENVIRONMENT_FILE_BYTES + 1)
    finally:
        if environment_fd >= 0:
            os.close(environment_fd)
    if len(raw) > MAX_ENVIRONMENT_FILE_BYTES:
        raise LauncherError("automation_environment_file_too_large")
    try:
        text = raw.decode("utf-8")
    except UnicodeError as error:
        raise LauncherError("automation_environment_file_invalid") from error

    values: dict[str, str] = {}
    for line_number, raw_line in enumerate(text.splitlines(), 1):
        if not raw_line.strip() or raw_line.lstrip().startswith("#"):
            continue
        try:
            tokens = shlex.split(raw_line, comments=True, posix=True)
        except ValueError as error:
            raise LauncherError("automation_environment_file_invalid") from error
        if len(tokens) != 1 or "=" not in tokens[0]:
            raise LauncherError("automation_environment_file_invalid")
        key, value = tokens[0].split("=", 1)
        if key not in TOKEN_ENV_ALLOWLIST or key in values:
            raise LauncherError("automation_environment_key_invalid")
        if not value or any(character == "\0" for character in value):
            raise LauncherError("automation_environment_value_invalid")
        values[key] = value
    return values


def _clean_environment(
    source: Mapping[str, str],
    token_fd: int,
    *,
    expected_uid: int,
    expected_gid: int,
) -> dict[str, str]:
    environment = {"PATH": SAFE_PATH}
    for name in TOKEN_ENV_ALLOWLIST:
        value = source.get(name)
        if value:
            environment[name] = value
    endpoint = environment.get("KSHIFT_AUTOMATION_ENDPOINT")
    if not endpoint:
        raise LauncherError("automation_endpoint_missing")
    ca_path = environment.get("KSHIFT_AUTOMATION_CA_PATH")
    if not ca_path:
        raise LauncherError("automation_ca_path_missing")
    _validate_endpoint(endpoint)
    _validate_ca_file(
        Path(ca_path),
        expected_uid=expected_uid,
        expected_gid=expected_gid,
    )
    domain = environment.get("KSHIFT_AUTOMATION_TLS_DOMAIN")
    if domain:
        _validate_tls_domain(domain)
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
        if config.environment_file is not None:
            selected_environment = _read_environment_file(
                config.environment_file,
                expected_uid=expected_uid,
                expected_gid=expected_gid,
            )
        else:
            selected_environment = source_environment
        environment = _clean_environment(
            selected_environment,
            token_fd,
            expected_uid=expected_uid,
            expected_gid=expected_gid,
        )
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


def _linux_libc() -> ctypes.CDLL:
    return ctypes.CDLL(None, use_errno=True)


def _set_no_new_privileges() -> None:
    if not sys.platform.startswith("linux"):
        return
    libc = _linux_libc()
    if libc.prctl(38, 1, 0, 0, 0) != 0:
        raise LauncherError("no_new_privileges_failed")
    if libc.prctl(39, 0, 0, 0, 0) != 1:
        raise LauncherError("no_new_privileges_failed")


def _linux_saved_ids_match(uid: int, gid: int) -> bool:
    libc = _linux_libc()
    real_uid = ctypes.c_uint32()
    effective_uid = ctypes.c_uint32()
    saved_uid = ctypes.c_uint32()
    real_gid = ctypes.c_uint32()
    effective_gid = ctypes.c_uint32()
    saved_gid = ctypes.c_uint32()
    if libc.getresuid(ctypes.byref(real_uid), ctypes.byref(effective_uid), ctypes.byref(saved_uid)) != 0:
        return False
    if libc.getresgid(ctypes.byref(real_gid), ctypes.byref(effective_gid), ctypes.byref(saved_gid)) != 0:
        return False
    return (
        real_uid.value == uid
        and effective_uid.value == uid
        and saved_uid.value == uid
        and real_gid.value == gid
        and effective_gid.value == gid
        and saved_gid.value == gid
    )


def drop_privileges(target_uid: int, target_gid: int) -> None:
    try:
        os.setgroups([])
        if hasattr(os, "setresgid") and hasattr(os, "setresuid"):
            os.setresgid(target_gid, target_gid, target_gid)
            os.setresuid(target_uid, target_uid, target_uid)
        else:
            os.setgid(target_gid)
            os.setuid(target_uid)
        os.umask(0o077)
        saved_ids_match = (
            _linux_saved_ids_match(target_uid, target_gid)
            if sys.platform.startswith("linux")
            else True
        )
        if (
            os.getuid() != target_uid
            or os.geteuid() != target_uid
            or os.getgid() != target_gid
            or os.getegid() != target_gid
            or os.getgroups() != []
            or not saved_ids_match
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
    set_no_new_privileges_fn: Callable[[], None] = _set_no_new_privileges,
    execve_fn: Callable[[str, list[str], Mapping[str, str]], object] = os.execve,
) -> None:
    try:
        _close_unrelated_fds(plan.token_fd)
        os.chdir("/")
        drop_privileges_fn(plan.target_uid, plan.target_gid)
        set_no_new_privileges_fn()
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
    parser.add_argument("--environment-file")
    parsed = parser.parse_args(launcher_arguments)
    return LaunchConfig(
        credential_root=Path(parsed.credential_root),
        credential_file=Path(parsed.credential_file),
        service_user=parsed.service_user,
        service_group=parsed.service_group,
        executable=Path(parsed.executable),
        executor_args=_executor_arguments(executor_arguments),
        environment_file=Path(parsed.environment_file) if parsed.environment_file else None,
    )


def main(argv: Sequence[str] | None = None) -> int:
    try:
        if os.geteuid() != 0:
            raise LauncherError("root_required")
        validate_python_isolation()
        launcher_path = Path(os.path.abspath(__file__))
        global _ACL_MODULE
        _ACL_MODULE = validate_trusted_bundle(launcher_path)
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
