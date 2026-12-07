from __future__ import annotations

import fcntl
import grp
import json
import os
import plistlib
import pwd
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEPLOY = ROOT / "deploy"
LAUNCHER = DEPLOY / "workflow_automation_launcher.py"
sys.path.insert(0, str(DEPLOY))

import workflow_automation_launcher as launcher


class WorkflowAutomationLauncherTests(unittest.TestCase):
    def setUp(self) -> None:
        self.user = pwd.getpwuid(os.getuid())
        self.group = grp.getgrgid(os.getgid())
        self.temporary = tempfile.TemporaryDirectory(prefix="kshift-automation-launcher.")
        self.root = Path(os.path.realpath(self.temporary.name))
        self.root.chmod(0o700)
        self.token = self.root / "workflow-automation.token"
        self.token.write_bytes(b"test-bearer-that-is-never-argv-or-env")
        self.token.chmod(0o600)
        self.executor = self.root / "kshift-workflow-automation"
        self.executor.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        self.executor.chmod(0o755)
        self.environment = {
            "KSHIFT_AUTOMATION_ENDPOINT": "https://127.0.0.1:7443",
            "KSHIFT_AUTOMATION_CA_PATH": "/secure/kshift-ca.pem",
            "KSHIFT_AUTOMATION_TLS_DOMAIN": "kshift.internal",
            "KSHIFT_AUTOMATION_TOKEN": "must-not-pass",
            "HOME": "/Users/developer",
            "LD_PRELOAD": "/tmp/must-not-pass.dylib",
        }

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def config(self, **overrides: object) -> launcher.LaunchConfig:
        values = {
            "credential_root": self.root,
            "credential_file": self.token,
            "service_user": self.user.pw_name,
            "service_group": self.group.gr_name,
            "executable": self.executor,
            "executor_args": ("prepare", "--journal", "/secure/journal.json", "--command", "/secure/command.json"),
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
                    "KSHIFT_AUTOMATION_CA_PATH": "/secure/kshift-ca.pem",
                    "KSHIFT_AUTOMATION_TLS_DOMAIN": "kshift.internal",
                    launcher.TOKEN_ENVIRONMENT: str(plan.token_fd),
                },
            )
            self.assertNotIn("test-bearer", " ".join(plan.argv))
            self.assertNotIn("test-bearer", json.dumps(plan.environment))
        finally:
            plan.close()

    def test_rejects_relative_paths_and_non_direct_credential(self) -> None:
        self.assert_launcher_error(
            "path_must_be_absolute_and_canonical",
            launcher.prepare_launch,
            self.config(credential_file=Path("relative.token")),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )
        child = self.root / "child"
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
        symlink = self.root / "credential-link"
        symlink.symlink_to(self.token)
        self.assert_launcher_error(
            "credential_open_failed",
            launcher.prepare_launch,
            self.config(credential_file=symlink),
            self.environment,
            expected_uid=os.getuid(),
            expected_gid=os.getgid(),
        )

        self.assert_launcher_error(
            "path_owner_invalid",
            launcher._open_credential,
            self.root,
            self.token,
            expected_uid=os.getuid() + 1,
            expected_gid=os.getgid() + 1,
        )

        self.token.chmod(0o640)
        self.assert_launcher_error(
            "credential_mode_invalid",
            self.prepare,
        )
        self.token.chmod(0o600)

        hardlink = self.root / "credential-hardlink"
        os.link(self.token, hardlink)
        self.assert_launcher_error("credential_hardlink_invalid", self.prepare)
        hardlink.unlink()

        self.root.chmod(0o755)
        self.assert_launcher_error("credential_parent_mode_invalid", self.prepare)
        self.root.chmod(0o700)

    def test_rejects_executor_not_owned_or_not_executable(self) -> None:
        self.executor.chmod(0o644)
        self.assert_launcher_error("executable_not_executable", self.prepare)
        self.executor.chmod(0o755)
        self.executor.chmod(0o775)
        self.assert_launcher_error("executable_group_or_other_writable", self.prepare)
        self.executor.chmod(0o755)
        self.assert_launcher_error(
            "path_owner_invalid",
            launcher._validate_executable,
            self.executor,
            expected_uid=os.getuid() + 1,
            expected_gid=os.getgid() + 1,
        )
        symlink = self.root / "executor-link"
        symlink.symlink_to(self.executor)
        self.assert_launcher_error(
            "executable_open_failed",
            self.prepare,
            self.config(executable=symlink),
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

    def test_parse_requires_separator_and_forwards_only_executor_arguments(self) -> None:
        config = launcher.parse_args(
            [
                "--credential-root",
                str(self.root),
                "--credential-file",
                str(self.token),
                "--service-user",
                self.user.pw_name,
                "--service-group",
                self.group.gr_name,
                "--executable",
                str(self.executor),
                "--",
                "recover",
                "--journal",
                "/secure/journal.json",
            ]
        )
        self.assertEqual(config.executor_args, ("recover", "--journal", "/secure/journal.json"))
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
                    self.root,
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
                            "stdio_kept": all(os.isatty(fd) or fcntl.fcntl(fd, fcntl.F_GETFD) >= 0 for fd in (0, 1, 2)),
                        }
                    )
                    result.write_text(json.dumps(observed), encoding="utf-8")
                    os._exit(0)

                launcher.execute_plan(
                    plan,
                    drop_privileges_fn=lambda _uid, _gid: None,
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
        self.assertEqual(payload["argv"][1:], ["prepare", "--journal", "/secure/journal.json", "--command", "/secure/command.json"])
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
                str(LAUNCHER),
                "--credential-root",
                str(self.root),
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

    @unittest.skipUnless(os.geteuid() == 0, "root unavailable; actual credential unreadability after drop is not run")
    def test_actual_privilege_drop_cannot_reopen_root_owned_credential(self) -> None:
        nobody = pwd.getpwnam("nobody")
        nobody_group = grp.getgrgid(nobody.pw_gid)
        read_fd, write_fd = os.pipe()
        child = os.fork()
        if child == 0:
            os.close(read_fd)
            try:
                launcher.drop_privileges(nobody.pw_uid, nobody_group.gr_gid)
                try:
                    os.open(self.token, os.O_RDONLY)
                except PermissionError:
                    os.write(write_fd, b"denied")
                else:
                    os.write(write_fd, b"readable")
            except BaseException as error:
                os.write(write_fd, type(error).__name__.encode("ascii", "ignore"))
            os._exit(0)
        os.close(write_fd)
        result = os.read(read_fd, 64)
        os.close(read_fd)
        os.waitpid(child, 0)
        self.assertEqual(result, b"denied")

    @unittest.skipUnless(sys.platform == "darwin", "macOS ACL syntax")
    def test_rejects_extended_acl_on_credential(self) -> None:
        acl = subprocess.run(
            ["chmod", "+a", "everyone allow read", str(self.token)],
            text=True,
            capture_output=True,
            check=False,
        )
        if acl.returncode != 0:
            self.skipTest("chmod +a is not available")
        self.assert_launcher_error("credential_has_acl", self.prepare)


class WorkflowAutomationServiceTemplateTests(unittest.TestCase):
    def test_macos_launchd_template_is_parseable_and_never_contains_token(self) -> None:
        template = ROOT / "ops" / "launchd" / "com.wyz541.kshift.workflow-automation.plist.example"
        payload = plistlib.loads(template.read_bytes())
        arguments = payload["ProgramArguments"]
        environment = payload["EnvironmentVariables"]
        self.assertFalse(payload.get("UserName"))
        self.assertIn("--credential-file", arguments)
        self.assertNotIn(launcher.TOKEN_ENVIRONMENT, environment)
        self.assertNotIn("TOKEN=", template.read_text(encoding="utf-8"))

    def test_linux_systemd_template_keeps_token_out_of_environment(self) -> None:
        template = ROOT / "ops" / "systemd" / "com.wyz541.kshift.workflow-automation.service.example"
        text = template.read_text(encoding="utf-8")
        self.assertIn("workflow-automation-launcher", text)
        self.assertIn("--credential-file", text)
        self.assertIn("EnvironmentFile=", text)
        self.assertNotIn("KSHIFT_AUTOMATION_TOKEN=", text)

    def test_release_bundle_packages_trusted_launcher_assets(self) -> None:
        build = (ROOT / "release" / "platform" / "build-server.sh").read_text(encoding="utf-8")
        for marker in (
            "-p kshift-workflow-automation",
            'staging/libexec/kshift-workflow-automation',
            'staging/libexec/workflow-automation-launcher',
            'staging/libexec/acl.py',
        ):
            self.assertIn(marker, build)


if __name__ == "__main__":
    unittest.main()
