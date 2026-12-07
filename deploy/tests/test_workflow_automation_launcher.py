from __future__ import annotations

import fcntl
import grp
import json
import os
import plistlib
import pwd
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEPLOY = ROOT / "deploy"
LAUNCHER = DEPLOY / "workflow_automation_launcher.py"
ACL_HELPER = DEPLOY / "acl.py"
sys.path.insert(0, str(DEPLOY))

import workflow_automation_launcher as launcher


class WorkflowAutomationLauncherTests(unittest.TestCase):
    def setUp(self) -> None:
        self.user = pwd.getpwuid(os.getuid())
        self.group = grp.getgrgid(os.getgid())
        self.temporary = tempfile.TemporaryDirectory(prefix="kshift-automation-launcher.")
        self.root = Path(os.path.realpath(self.temporary.name))
        self.root.chmod(0o700)
        self.trusted = self.root / "trusted"
        self.trusted.mkdir(mode=0o755)
        self.trusted.chmod(0o755)
        self.launcher_copy = self.trusted / launcher.LAUNCHER_NAME
        shutil.copyfile(LAUNCHER, self.launcher_copy)
        self.launcher_copy.chmod(0o755)
        self.acl_helper = self.trusted / launcher.ACL_HELPER_NAME
        shutil.copyfile(ACL_HELPER, self.acl_helper)
        self.acl_helper.chmod(0o644)
        self.credential_root = self.root / "secrets"
        self.credential_root.mkdir(mode=0o700)
        self.credential_root.chmod(0o700)
        self.token = self.credential_root / "workflow-automation.token"
        self.token.write_bytes(b"test-bearer-that-is-never-argv-or-env")
        self.token.chmod(0o600)
        self.executor = self.trusted / "kshift-workflow-automation"
        self.executor.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        self.executor.chmod(0o755)
        self.ca = self.root / "kshift-ca.pem"
        self.ca.write_text("test-ca", encoding="utf-8")
        self.ca.chmod(0o644)
        self.environment_file = self.root / "workflow-automation.env"
        self.environment_file.write_text(
            "\n".join(
                [
                    "KSHIFT_AUTOMATION_ENDPOINT=https://127.0.0.1:7443",
                    f"KSHIFT_AUTOMATION_CA_PATH={self.ca}",
                    "KSHIFT_AUTOMATION_TLS_DOMAIN=kshift.internal",
                ]
            )
            + "\n",
            encoding="utf-8",
        )
        self.environment_file.chmod(0o600)
        self.environment = {
            "KSHIFT_AUTOMATION_ENDPOINT": "https://127.0.0.1:7443",
            "KSHIFT_AUTOMATION_CA_PATH": str(self.ca),
            "KSHIFT_AUTOMATION_TLS_DOMAIN": "kshift.internal",
            "KSHIFT_AUTOMATION_TOKEN": "must-not-pass",
            "HOME": "/Users/developer",
            "LD_PRELOAD": "/tmp/must-not-pass.dylib",
        }

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def config(self, **overrides: object) -> launcher.LaunchConfig:
        values = {
            "credential_root": self.credential_root,
            "credential_file": self.token,
            "service_user": self.user.pw_name,
            "service_group": self.group.gr_name,
            "executable": self.executor,
            "executor_args": (
                "prepare",
                "--journal",
                "/secure/journal.json",
                "--command",
                "/secure/command.json",
            ),
            "environment_file": None,
        }
        values.update(overrides)
        return launcher.LaunchConfig(**values)

    def prepare(self, config: launcher.LaunchConfig | None = None) -> launcher.LaunchPlan:
        return launcher.prepare_launch(
            config or self.config(),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )

    def assert_launcher_error(self, code: str, function, *args, **kwargs) -> None:
        with self.assertRaises(launcher.LauncherError) as raised:
            function(*args, **kwargs)
        self.assertEqual(raised.exception.code, code)

    def test_validates_and_opens_credential_without_reading_it(self) -> None:
        plan = self.prepare()
        try:
            self.assertGreaterEqual(plan.token_fd, 3)
            self.assertTrue(os.get_inheritable(plan.token_fd))
            self.assertEqual(os.fstat(plan.token_fd).st_size, self.token.stat().st_size)
            self.assertEqual(
                plan.environment,
                {
                    "PATH": launcher.SAFE_PATH,
                    "KSHIFT_AUTOMATION_ENDPOINT": "https://127.0.0.1:7443",
                    "KSHIFT_AUTOMATION_CA_PATH": str(self.ca),
                    "KSHIFT_AUTOMATION_TLS_DOMAIN": "kshift.internal",
                    launcher.TOKEN_ENVIRONMENT: str(plan.token_fd),
                },
            )
            self.assertNotIn("test-bearer", " ".join(plan.argv))
            self.assertNotIn("test-bearer", json.dumps(plan.environment))
        finally:
            plan.close()

    def test_validates_trusted_launcher_acl_helper_and_directory(self) -> None:
        module = launcher.validate_trusted_bundle(
            self.launcher_copy,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.assertTrue(callable(module.has_acl_fd))

        self.trusted.chmod(0o750)
        self.assert_launcher_error(
            "trusted_directory_mode_invalid",
            launcher.validate_trusted_bundle,
            self.launcher_copy,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.trusted.chmod(0o755)

        self.launcher_copy.chmod(0o644)
        self.assert_launcher_error(
            "file_mode_invalid",
            launcher.validate_trusted_bundle,
            self.launcher_copy,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.launcher_copy.chmod(0o755)

        self.acl_helper.chmod(0o755)
        self.assert_launcher_error(
            "file_mode_invalid",
            launcher.validate_trusted_bundle,
            self.launcher_copy,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.acl_helper.chmod(0o644)

        self.assert_launcher_error(
            "path_owner_invalid",
            launcher.validate_trusted_bundle,
            self.launcher_copy,
            expected_uid=os.getuid() + 1,
            expected_gid=os.getgid() + 1,
        )

    def test_rejects_setid_launcher_and_acl_helper(self) -> None:
        self.launcher_copy.chmod(0o4755)
        self.assert_launcher_error(
            "file_setid_forbidden",
            launcher.validate_trusted_bundle,
            self.launcher_copy,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.launcher_copy.chmod(0o755)
        self.acl_helper.chmod(0o2655)
        self.assert_launcher_error(
            "file_setid_forbidden",
            launcher.validate_trusted_bundle,
            self.launcher_copy,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.acl_helper.chmod(0o644)

    def test_isolated_python_is_required(self) -> None:
        self.assert_launcher_error("isolated_python_required", launcher.validate_python_isolation)
        code = (
            "import importlib.util,sys;"
            f"spec=importlib.util.spec_from_file_location('launcher',{str(LAUNCHER)!r});"
            "module=importlib.util.module_from_spec(spec);"
            "sys.modules['launcher']=module;"
            "spec.loader.exec_module(module);"
            "module.validate_python_isolation()"
        )
        result = subprocess.run(
            [sys.executable, "-I", "-c", code],
            cwd=ROOT,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_rejects_relative_paths_and_non_direct_credential(self) -> None:
        self.assert_launcher_error(
            "path_must_be_absolute_and_canonical",
            launcher.prepare_launch,
            self.config(credential_file=Path("relative.token")),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        child = self.credential_root / "child"
        child.mkdir(mode=0o700)
        nested = child / "workflow-automation.token"
        nested.write_text("nested", encoding="utf-8")
        nested.chmod(0o600)
        self.assert_launcher_error(
            "credential_must_be_direct_child_of_root",
            launcher.prepare_launch,
            self.config(credential_file=nested),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )

    def test_rejects_symlink_wrong_owner_mode_hardlink_and_parent_mode(self) -> None:
        symlink = self.credential_root / "credential-link"
        symlink.symlink_to(self.token)
        self.assert_launcher_error(
            "file_open_failed",
            launcher.prepare_launch,
            self.config(credential_file=symlink),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )

        self.assert_launcher_error(
            "path_owner_invalid",
            launcher._open_credential,
            self.credential_root,
            self.token,
            expected_uid=os.getuid() + 1,
            expected_gid=os.getgid() + 1,
        )

        self.token.chmod(0o640)
        self.assert_launcher_error("file_mode_invalid", self.prepare)
        self.token.chmod(0o600)

        hardlink = self.credential_root / "credential-hardlink"
        os.link(self.token, hardlink)
        self.assert_launcher_error("file_hardlink_invalid", self.prepare)
        hardlink.unlink()

        self.credential_root.chmod(0o755)
        self.assert_launcher_error("parent_mode_invalid", self.prepare)
        self.credential_root.chmod(0o700)

    def test_rejects_setid_and_unsafe_executor_modes(self) -> None:
        self.executor.chmod(0o644)
        self.assert_launcher_error("executable_not_executable", self.prepare)
        self.executor.chmod(0o775)
        self.assert_launcher_error("file_group_or_other_writable", self.prepare)
        self.executor.chmod(0o4755)
        self.assert_launcher_error("file_setid_forbidden", self.prepare)
        self.executor.chmod(0o2755)
        self.assert_launcher_error("file_setid_forbidden", self.prepare)
        self.executor.chmod(0o755)
        self.assert_launcher_error(
            "path_owner_invalid",
            launcher._validate_executable,
            self.executor,
            expected_uid=os.getuid() + 1,
            expected_gid=os.getgid() + 1,
        )
        symlink = self.trusted / "executor-link"
        symlink.symlink_to(self.executor)
        self.assert_launcher_error(
            "file_open_failed",
            self.prepare,
            self.config(executable=symlink),
        )

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux file capabilities")
    def test_rejects_detected_linux_file_capabilities(self) -> None:
        original = launcher._has_linux_file_capabilities
        launcher._has_linux_file_capabilities = lambda _fd: True
        try:
            self.assert_launcher_error("file_capabilities_forbidden", self.prepare)
        finally:
            launcher._has_linux_file_capabilities = original

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux file capabilities")
    def test_rejects_linux_file_capabilities(self) -> None:
        setcap = shutil.which("setcap")
        if setcap is None:
            self.skipTest("setcap is unavailable")
        result = subprocess.run(
            [setcap, "cap_net_bind_service=ep", str(self.executor)],
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode != 0:
            self.skipTest("setcap requires unavailable privileges")
        self.assert_launcher_error("file_capabilities_forbidden", self.prepare)

    def test_environment_file_is_validated_and_used(self) -> None:
        plan = self.prepare(self.config(environment_file=self.environment_file))
        try:
            self.assertEqual(plan.environment["KSHIFT_AUTOMATION_ENDPOINT"], "https://127.0.0.1:7443")
            self.assertEqual(plan.environment["KSHIFT_AUTOMATION_CA_PATH"], str(self.ca))
        finally:
            plan.close()

        self.environment_file.chmod(0o644)
        self.assert_launcher_error(
            "file_mode_invalid",
            self.prepare,
            self.config(environment_file=self.environment_file),
        )
        self.environment_file.chmod(0o600)

        symlink = self.root / "environment-link"
        symlink.symlink_to(self.environment_file)
        self.assert_launcher_error(
            "file_open_failed",
            self.prepare,
            self.config(environment_file=symlink),
        )

        self.environment_file.write_text("UNLISTED=value\n", encoding="utf-8")
        self.environment_file.chmod(0o600)
        self.assert_launcher_error(
            "automation_environment_key_invalid",
            self.prepare,
            self.config(environment_file=self.environment_file),
        )

        self.assert_launcher_error(
            "path_owner_invalid",
            launcher._read_environment_file,
            self.environment_file,
            expected_uid=os.getuid() + 1,
            expected_gid=os.getgid() + 1,
        )

        self.root.chmod(0o777)
        self.assert_launcher_error(
            "path_group_or_other_writable",
            launcher.prepare_launch,
            self.config(environment_file=self.environment_file),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.root.chmod(0o700)

    def test_rejects_endpoint_ca_and_domain_boundary_changes(self) -> None:
        for endpoint in (
            "http://127.0.0.1:7443",
            "https://user@127.0.0.1:7443",
            "https://127.0.0.1:7443/path",
            "https://127.0.0.1:7443?query=1",
        ):
            environment = dict(self.environment)
            environment["KSHIFT_AUTOMATION_ENDPOINT"] = endpoint
            self.assert_launcher_error(
                "automation_endpoint_invalid",
                launcher.prepare_launch,
                self.config(),
                environment,
                expected_uid=os.getuid(),
                expected_gid=os.getgid(),
            )

        ca_symlink = self.root / "ca-link.pem"
        ca_symlink.symlink_to(self.ca)
        environment = dict(self.environment)
        environment["KSHIFT_AUTOMATION_CA_PATH"] = str(ca_symlink)
        self.assert_launcher_error(
            "file_open_failed",
            launcher.prepare_launch,
            self.config(),
            environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )

        self.ca.chmod(0o666)
        self.assert_launcher_error(
            "file_mode_invalid",
            launcher.prepare_launch,
            self.config(),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.ca.chmod(0o644)

        environment = dict(self.environment)
        environment["KSHIFT_AUTOMATION_TLS_DOMAIN"] = "bad/domain"
        self.assert_launcher_error(
            "automation_tls_domain_invalid",
            launcher.prepare_launch,
            self.config(),
            environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )

    def test_rejects_missing_environment_and_invalid_operation(self) -> None:
        missing = dict(self.environment)
        missing.pop("KSHIFT_AUTOMATION_ENDPOINT")
        self.assert_launcher_error(
            "automation_endpoint_missing",
            launcher.prepare_launch,
            self.config(),
            missing,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        self.assert_launcher_error(
            "executor_operation_invalid",
            self.prepare,
            self.config(executor_args=("delete",)),
        )

    def test_parse_environment_file_and_forward_executor_arguments(self) -> None:
        config = launcher.parse_args(
            [
                "--credential-root",
                str(self.credential_root),
                "--credential-file",
                str(self.token),
                "--service-user",
                self.user.pw_name,
                "--service-group",
                self.group.gr_name,
                "--executable",
                str(self.executor),
                "--environment-file",
                str(self.environment_file),
                "--",
                "recover",
                "--journal",
                "/secure/journal.json",
            ]
        )
        self.assertEqual(config.executor_args, ("recover", "--journal", "/secure/journal.json"))
        self.assertEqual(config.environment_file, self.environment_file)
        self.assert_launcher_error("executor_separator_missing", launcher.parse_args, ["recover"])

    @unittest.skipUnless(hasattr(os, "fork"), "requires Unix fork")
    def test_closed_stdio_still_yields_nonstdio_token_descriptor(self) -> None:
        result = self.root / "fd-result.json"
        child = os.fork()
        if child == 0:
            try:
                os.close(0)
                os.close(1)
                os.close(2)
                token_fd = launcher._open_credential(
                    self.credential_root,
                    self.token,
                    expected_uid=os.getuid(),
                    expected_gid=os.getgid(),
                )
                output = os.open(result, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                os.write(output, json.dumps({"fd": token_fd}).encode("utf-8"))
                os.close(output)
                os.close(token_fd)
                os._exit(0)
            except BaseException as error:
                output = os.open(result, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                os.write(output, json.dumps({"error": type(error).__name__}).encode("utf-8"))
                os.close(output)
                os._exit(1)
        _, status = os.waitpid(child, 0)
        self.assertTrue(os.WIFEXITED(status))
        self.assertEqual(os.WEXITSTATUS(status), 0)
        payload = json.loads(result.read_text(encoding="utf-8"))
        self.assertGreaterEqual(payload["fd"], 3)

    @unittest.skipUnless(hasattr(os, "fork"), "requires Unix fork")
    def test_child_exec_receives_only_token_fd_and_sanitized_environment(self) -> None:
        plan = self.prepare()
        result = self.root / "child-result.json"
        child = os.fork()
        if child == 0:
            try:
                unrelated_read, unrelated_write = os.pipe()
                observed: dict[str, object] = {}

                def observe(executable: str, argv: list[str], environment: dict[str, str]) -> None:
                    token_fd = int(environment[launcher.TOKEN_ENVIRONMENT])
                    os.lseek(token_fd, 0, os.SEEK_SET)
                    token = os.read(token_fd, 256).decode("utf-8")
                    try:
                        fcntl.fcntl(unrelated_read, fcntl.F_GETFD)
                        fcntl.fcntl(unrelated_write, fcntl.F_GETFD)
                        extra_closed = False
                    except OSError:
                        extra_closed = True
                    observed.update(
                        {
                            "executable": executable,
                            "argv": argv,
                            "environment": environment,
                            "token": token,
                            "extra_fd_closed": extra_closed,
                            "stdio_kept": all(
                                os.isatty(fd) or fcntl.fcntl(fd, fcntl.F_GETFD) >= 0
                                for fd in (0, 1, 2)
                            ),
                        }
                    )
                    result.write_text(json.dumps(observed), encoding="utf-8")
                    os._exit(0)

                launcher.execute_plan(
                    plan,
                    drop_privileges_fn=lambda _uid, _gid: None,
                    set_no_new_privileges_fn=lambda: None,
                    execve_fn=observe,
                )
            except BaseException as error:
                result.write_text(json.dumps({"error": type(error).__name__}), encoding="utf-8")
                os._exit(1)
        _, status = os.waitpid(child, 0)
        self.assertTrue(os.WIFEXITED(status))
        self.assertEqual(os.WEXITSTATUS(status), 0)
        payload = json.loads(result.read_text(encoding="utf-8"))
        self.assertEqual(payload["executable"], str(self.executor))
        self.assertEqual(payload["argv"][0], str(self.executor))
        self.assertEqual(
            payload["argv"][1:],
            ["prepare", "--journal", "/secure/journal.json", "--command", "/secure/command.json"],
        )
        self.assertEqual(payload["token"], "test-bearer-that-is-never-argv-or-env")
        self.assertTrue(payload["extra_fd_closed"])
        self.assertTrue(payload["stdio_kept"])
        self.assertEqual(
            set(payload["environment"]),
            {
                "PATH",
                "KSHIFT_AUTOMATION_ENDPOINT",
                "KSHIFT_AUTOMATION_CA_PATH",
                "KSHIFT_AUTOMATION_TLS_DOMAIN",
                launcher.TOKEN_ENVIRONMENT,
            },
        )

    @unittest.skipUnless(sys.platform.startswith("linux"), "Linux prctl")
    def test_sets_no_new_privileges(self) -> None:
        result = self.root / "nnp-result.json"
        child = os.fork()
        if child == 0:
            try:
                launcher._set_no_new_privileges()
                status = Path("/proc/self/status").read_text(encoding="utf-8")
                enabled = any(
                    line.split() == ["NoNewPrivs:", "1"] for line in status.splitlines()
                )
                result.write_text(json.dumps({"enabled": enabled}), encoding="utf-8")
                os._exit(0)
            except BaseException as error:
                result.write_text(json.dumps({"error": type(error).__name__}), encoding="utf-8")
                os._exit(1)
        _, status = os.waitpid(child, 0)
        self.assertTrue(os.WIFEXITED(status))
        self.assertEqual(os.WEXITSTATUS(status), 0)
        self.assertTrue(json.loads(result.read_text(encoding="utf-8"))["enabled"])

    @unittest.skipIf(os.geteuid() == 0, "root would be able to drop privileges during this unit test")
    def test_non_root_drop_failure_fails_closed(self) -> None:
        self.assert_launcher_error(
            "privilege_drop_failed",
            launcher.drop_privileges,
            os.getuid(),
            os.getgid(),
        )

    @unittest.skipIf(os.geteuid() == 0, "non-root startup refusal is not available to a root test runner")
    def test_non_root_startup_refusal_does_not_echo_environment_secrets(self) -> None:
        secret = "bearer-must-not-appear-in-output"
        environment = dict(os.environ)
        environment["KSHIFT_AUTOMATION_TOKEN"] = secret
        result = subprocess.run(
            [
                sys.executable,
                "-I",
                str(LAUNCHER),
                "--credential-root",
                str(self.credential_root),
                "--credential-file",
                str(self.token),
                "--service-user",
                self.user.pw_name,
                "--service-group",
                self.group.gr_name,
                "--executable",
                str(self.executor),
                "--",
                "execute",
                "--journal",
                "/secure/journal.json",
            ],
            cwd=ROOT,
            env=environment,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("root_required", result.stderr)
        self.assertNotIn(secret, result.stdout)
        self.assertNotIn(secret, result.stderr)

    @unittest.skipUnless(os.geteuid() == 0, "root unavailable; full execute_plan identity/FD test is not run")
    def test_root_only_execute_plan_exec_identity_fd_and_reopen_denial(self) -> None:
        nobody = pwd.getpwnam("nobody")
        nobody_group = grp.getgrgid(nobody.pw_gid)
        physical_tmp = Path(os.path.realpath("/tmp"))
        with tempfile.TemporaryDirectory(prefix="kshift-launcher-root.", dir=physical_tmp) as temporary:
            base = Path(temporary)
            base.chmod(0o755)
            trusted = base / "trusted"
            trusted.mkdir(mode=0o755)
            secrets = base / "secrets"
            secrets.mkdir(mode=0o700)
            token = secrets / "workflow-automation.token"
            token.write_text("root-only-bearer", encoding="utf-8")
            token.chmod(0o600)
            ca = base / "ca.pem"
            ca.write_text("test-ca", encoding="utf-8")
            ca.chmod(0o644)
            result = base / "result.json"
            result.write_text("", encoding="utf-8")
            result.chmod(0o666)
            helper = trusted / "kshift-workflow-automation"
            helper.write_text(
                """#!/usr/bin/python3
import json
import os
import sys

token_fd = int(os.environ["KSHIFT_AUTOMATION_TOKEN_FD"])
os.lseek(token_fd, 0, os.SEEK_SET)
token = os.read(token_fd, 8193).decode("utf-8")
token_path = sys.argv[sys.argv.index("--command") + 1]
try:
    os.open(token_path, os.O_RDONLY)
except PermissionError:
    reopen_denied = True
else:
    reopen_denied = False
no_new_privs = None
try:
    with open("/proc/self/status", encoding="utf-8") as handle:
        for line in handle:
            if line.startswith("NoNewPrivs:"):
                no_new_privs = line.split()[1]
                break
except OSError:
    pass
payload = {
    "uid": os.getuid(),
    "euid": os.geteuid(),
    "gid": os.getgid(),
    "egid": os.getegid(),
    "groups": os.getgroups(),
    "token": token,
    "reopen_denied": reopen_denied,
    "token_fd": token_fd,
    "no_new_privs": no_new_privs,
}
with open(sys.argv[sys.argv.index("--journal") + 1], "w", encoding="utf-8") as handle:
    json.dump(payload, handle)
""",
                encoding="utf-8",
            )
            helper.chmod(0o755)
            config = launcher.LaunchConfig(
                credential_root=secrets,
                credential_file=token,
                service_user=nobody.pw_name,
                service_group=nobody_group.gr_name,
                executable=helper,
                executor_args=(
                    "execute",
                    "--journal",
                    str(result),
                    "--command",
                    str(token),
                ),
            )
            environment = {
                "KSHIFT_AUTOMATION_ENDPOINT": "https://127.0.0.1:7443",
                "KSHIFT_AUTOMATION_CA_PATH": str(ca),
            }
            child = os.fork()
            if child == 0:
                try:
                    plan = launcher.prepare_launch(config, environment)
                    launcher.execute_plan(plan)
                except launcher.LauncherError as error:
                    result.write_text(json.dumps({"error": error.code}), encoding="utf-8")
                    os._exit(2)
                except BaseException as error:
                    result.write_text(json.dumps({"error": type(error).__name__}), encoding="utf-8")
                    os._exit(3)
                os._exit(4)
            _, status = os.waitpid(child, 0)
            self.assertTrue(os.WIFEXITED(status))
            self.assertEqual(os.WEXITSTATUS(status), 0)
            payload = json.loads(result.read_text(encoding="utf-8"))
            self.assertEqual(payload["uid"], nobody.pw_uid)
            self.assertEqual(payload["euid"], nobody.pw_uid)
            self.assertEqual(payload["gid"], nobody_group.gr_gid)
            self.assertEqual(payload["egid"], nobody_group.gr_gid)
            self.assertEqual(payload["groups"], [])
            self.assertEqual(payload["token"], "root-only-bearer")
            self.assertGreaterEqual(payload["token_fd"], 3)
            self.assertTrue(payload["reopen_denied"])
            if sys.platform.startswith("linux"):
                self.assertEqual(payload["no_new_privs"], "1")

    @unittest.skipUnless(sys.platform == "darwin", "macOS ACL syntax")
    def test_rejects_extended_acl_on_credential_environment_and_trusted_assets(self) -> None:
        acl = subprocess.run(
            ["chmod", "+a", "everyone allow read", str(self.token)],
            text=True,
            capture_output=True,
            check=False,
        )
        if acl.returncode != 0:
            self.skipTest("chmod +a is not available")
        self.assert_launcher_error("file_has_acl", self.prepare)
        subprocess.run(["chmod", "-N", str(self.token)], check=True)

        acl = subprocess.run(
            ["chmod", "+a", "everyone allow read", str(self.environment_file)],
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(acl.returncode, 0, acl.stderr)
        self.assert_launcher_error(
            "file_has_acl",
            self.prepare,
            self.config(environment_file=self.environment_file),
        )
        subprocess.run(["chmod", "-N", str(self.environment_file)], check=True)

        for path in (self.launcher_copy, self.acl_helper):
            acl = subprocess.run(
                ["chmod", "+a", "everyone allow read", str(path)],
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(acl.returncode, 0, acl.stderr)
            self.assert_launcher_error(
                "file_has_acl",
                launcher.validate_trusted_bundle,
                self.launcher_copy,
                expected_uid=os.getuid(),
                expected_gid=os.getgid(),
            )
            subprocess.run(["chmod", "-N", str(path)], check=True)

        acl = subprocess.run(
            ["chmod", "+a", "everyone allow list", str(self.trusted)],
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(acl.returncode, 0, acl.stderr)
        self.assert_launcher_error(
            "path_has_acl",
            launcher.validate_trusted_bundle,
            self.launcher_copy,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )


class WorkflowAutomationServiceTemplateTests(unittest.TestCase):
    def test_macos_launchd_template_uses_isolated_python_and_no_token(self) -> None:
        template = ROOT / "ops" / "launchd" / "com.wyz541.kshift.workflow-automation.plist.example"
        payload = plistlib.loads(template.read_bytes())
        arguments = payload["ProgramArguments"]
        environment = payload["EnvironmentVariables"]
        self.assertFalse(payload.get("UserName"))
        self.assertEqual(arguments[0], "/usr/bin/python3")
        self.assertEqual(arguments[1], "-I")
        self.assertIn("--credential-file", arguments)
        self.assertNotIn(launcher.TOKEN_ENVIRONMENT, environment)
        self.assertNotIn("TOKEN=", template.read_text(encoding="utf-8"))

    def test_linux_systemd_template_uses_isolated_python_environment_file_and_no_token(self) -> None:
        template = ROOT / "ops" / "systemd" / "com.wyz541.kshift.workflow-automation.service.example"
        text = template.read_text(encoding="utf-8")
        self.assertNotIn("\nEnvironmentFile=", text)
        self.assertIn("/usr/bin/python3 -I", text)
        self.assertIn("--environment-file", text)
        self.assertIn("NoNewPrivileges=yes", text)
        self.assertNotIn("KSHIFT_AUTOMATION_TOKEN=", text)

    def test_archive_smoke_script_and_release_bundle_assets_are_declared(self) -> None:
        build = (ROOT / "release" / "platform" / "build-server.sh").read_text(encoding="utf-8")
        for marker in (
            "-p kshift-workflow-automation",
            'staging/libexec/kshift-workflow-automation',
            'staging/libexec/workflow-automation-launcher',
            'staging/libexec/acl.py',
        ):
            self.assertIn(marker, build)
        smoke = ROOT / "scripts" / "smoke-workflow-automation-bundle.sh"
        self.assertTrue(smoke.is_file())
        self.assertTrue(os.access(smoke, os.X_OK))


if __name__ == "__main__":
    unittest.main()
