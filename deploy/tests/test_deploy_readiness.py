from __future__ import annotations

import json
import grp
import os
import plistlib
import pwd
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ENV_HELPER = ROOT / "deploy" / "env_file.py"
RENDER_HELPER = ROOT / "deploy" / "render_config.py"
LOG_HELPER = ROOT / "deploy" / "log_files.py"
TRANSACTION_HELPER = ROOT / "deploy" / "transaction.py"


def write_env(path: Path, lines: list[str], mode: int = 0o600) -> None:
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    path.chmod(mode)


def run_helper(*arguments: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(ENV_HELPER), *arguments],
        cwd=ROOT,
        text=True,
        capture_output=True,
        check=False,
    )


class EnvironmentFileTests(unittest.TestCase):
    def test_values_are_literal_and_exec_does_not_run_shell(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-env-test.") as temporary:
            root = Path(temporary)
            marker = root / "must-not-exist"
            env_file = root / "kshift.env"
            literal = f"$(touch {marker})"
            write_env(
                env_file,
                [
                    "# deployment values are data",
                    "KSHIFT_DATABASE_URL='postgresql://user:pass@db/kshift'",
                    "export KSHIFT_AUTH_FILE=/secure/auth.json",
                    f"KSHIFT_TEST_VALUE='{literal}'",
                    "PATH='/opt/homebrew/bin:/usr/bin:/bin'",
                ],
            )
            result = run_helper(
                "exec",
                "--file",
                str(env_file),
                "--",
                sys.executable,
                "-c",
                "import os; print(os.environ['KSHIFT_TEST_VALUE'])",
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), literal)
            self.assertFalse(marker.exists())

    def test_rejects_duplicate_non_kshift_and_multi_token_assignments(self) -> None:
        cases = [
            ["KSHIFT_DATABASE_URL=one", "KSHIFT_DATABASE_URL=two"],
            ["HOME=/tmp"],
            ["KSHIFT_DATABASE_URL=one two"],
            ["KSHIFT_DATABASE_URL=one; touch /tmp/ignored"],
        ]
        for index, lines in enumerate(cases):
            with self.subTest(index=index), tempfile.TemporaryDirectory(
                prefix="kshift-env-invalid."
            ) as temporary:
                path = Path(temporary) / "kshift.env"
                write_env(path, lines)
                result = run_helper("validate", "--file", str(path))
                self.assertEqual(result.returncode, 2, result.stdout)

    def test_rejects_symlink_and_unsafe_mode(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-env-file.") as temporary:
            root = Path(temporary)
            target = root / "target.env"
            write_env(target, ["KSHIFT_DATABASE_URL=postgresql://db/kshift"])
            symlink = root / "symlink.env"
            symlink.symlink_to(target)
            self.assertEqual(run_helper("validate", "--file", str(symlink)).returncode, 2)

            target.chmod(0o640)
            self.assertEqual(run_helper("validate", "--file", str(target)).returncode, 2)

    def test_stage_freezes_the_validated_bytes(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-env-stage.") as temporary:
            root = Path(temporary)
            source = root / "source.env"
            staged = root / "staged.env"
            write_env(source, ["KSHIFT_TEST_VALUE=before"])
            result = run_helper(
                "stage", "--source", str(source), "--output", str(staged)
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            source.write_text("KSHIFT_TEST_VALUE=after\n", encoding="utf-8")
            source.chmod(0o600)
            staged_value = run_helper("get", "--file", str(staged), "--name", "KSHIFT_TEST_VALUE")
            self.assertEqual(staged_value.returncode, 0, staged_value.stderr)
            self.assertEqual(staged_value.stdout.strip(), "before")
            self.assertEqual(staged.stat().st_mode & 0o777, 0o600)

    def test_stage_rejects_acl_on_macos(self) -> None:
        if sys.platform != "darwin":
            self.skipTest("macOS ACL syntax")
        with tempfile.TemporaryDirectory(prefix="kshift-env-acl.") as temporary:
            root = Path(temporary)
            source = root / "source.env"
            staged = root / "staged.env"
            write_env(source, ["KSHIFT_TEST_VALUE=before"])
            acl = subprocess.run(
                ["chmod", "+a", "everyone allow read", str(source)],
                text=True,
                capture_output=True,
                check=False,
            )
            if acl.returncode != 0:
                self.skipTest("chmod +a is not available")
            result = run_helper(
                "stage", "--source", str(source), "--output", str(staged)
            )
            self.assertEqual(result.returncode, 2)
            self.assertIn("ACL", result.stderr)
    def test_rejects_group_or_other_writable_parent_directory(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-env-parent.") as temporary:
            root = Path(temporary)
            root.chmod(0o777)
            source = root / "source.env"
            write_env(source, ["KSHIFT_TEST_VALUE=before"])
            result = run_helper("validate", "--file", str(source))
            self.assertEqual(result.returncode, 2)
            self.assertIn("parent directory", result.stderr)

    def test_log_preparation_rejects_symlink_and_sets_mode(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-log-files.") as temporary:
            root = Path(temporary)
            user = pwd.getpwuid(os.getuid()).pw_name
            group = grp.getgrgid(os.getgid()).gr_name
            result = subprocess.run(
                [
                    sys.executable,
                    str(LOG_HELPER),
                    "prepare",
                    "--directory",
                    str(root),
                    "--owner",
                    user,
                    "--group",
                    group,
                ],
                cwd=ROOT,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            logs = sorted(root.glob("*.log"))
            self.assertEqual(len(logs), 10)
            self.assertTrue(all(path.stat().st_mode & 0o777 == 0o640 for path in logs))
            if sys.platform == "darwin":
                acl = subprocess.run(
                    ["chmod", "+a", "everyone allow read", str(root / "server.log")],
                    text=True,
                    capture_output=True,
                    check=False,
                )
                if acl.returncode == 0:
                    cleaned = subprocess.run(
                        [
                            sys.executable,
                            str(LOG_HELPER),
                            "prepare",
                            "--directory",
                            str(root),
                            "--owner",
                            user,
                            "--group",
                            group,
                        ],
                        cwd=ROOT,
                        text=True,
                        capture_output=True,
                        check=False,
                    )
                    self.assertEqual(cleaned.returncode, 0, cleaned.stderr)
                    metadata = subprocess.run(
                        ["/bin/ls", "-lde", str(root / "server.log")],
                        text=True,
                        capture_output=True,
                        check=False,
                    )
                    self.assertEqual(metadata.returncode, 0, metadata.stderr)
                    self.assertFalse(
                        any(
                            line.lstrip().split(maxsplit=1)[0].rstrip(':').isdigit()
                            for line in metadata.stdout.splitlines()[1:]
                            if line.strip()
                        )
                    )
                directory_acl = subprocess.run(
                    ["chmod", "+a", "everyone allow list", str(root)],
                    text=True,
                    capture_output=True,
                    check=False,
                )
                if directory_acl.returncode == 0:
                    cleaned_directory = subprocess.run(
                        [
                            sys.executable,
                            str(LOG_HELPER),
                            "prepare",
                            "--directory",
                            str(root),
                            "--owner",
                            user,
                            "--group",
                            group,
                        ],
                        cwd=ROOT,
                        text=True,
                        capture_output=True,
                        check=False,
                    )
                    self.assertEqual(cleaned_directory.returncode, 0, cleaned_directory.stderr)
                    directory_metadata = subprocess.run(
                        ["/bin/ls", "-lde", str(root)],
                        text=True,
                        capture_output=True,
                        check=False,
                    )
                    self.assertEqual(directory_metadata.returncode, 0, directory_metadata.stderr)
                    self.assertFalse(
                        any(
                            line.lstrip().split(maxsplit=1)[0].rstrip(':').isdigit()
                            for line in directory_metadata.stdout.splitlines()[1:]
                            if line.strip()
                        )
                    )
            (root / "server.log").unlink()
            (root / "server.log").symlink_to(root / "missing-target")
            result = subprocess.run(
                [
                    sys.executable,
                    str(LOG_HELPER),
                    "prepare",
                    "--directory",
                    str(root),
                    "--owner",
                    user,
                    "--group",
                    group,
                ],
                cwd=ROOT,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(result.returncode, 2)
            self.assertIn("cannot safely open log file", result.stderr)

    def test_listener_check_passes_and_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-listener.") as temporary:
            root = Path(temporary)
            env_file = root / "kshift.env"
            listener = socket.socket()
            listener.bind(("127.0.0.1", 0))
            listener.listen()
            host, port = listener.getsockname()
            write_env(env_file, [f"KSHIFT_BIND_ADDR={host}:{port}"])
            try:
                result = run_helper(
                    "check-listener", "--file", str(env_file), "--timeout", "1"
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout)["status"], "passed")
            finally:
                listener.close()
            result = run_helper(
                "check-listener", "--file", str(env_file), "--timeout", "0.2"
            )
            self.assertEqual(result.returncode, 2)

    def test_listener_requires_the_expected_pid(self) -> None:
        if shutil.which("lsof") is None:
            self.skipTest("lsof is not installed")
        with tempfile.TemporaryDirectory(prefix="kshift-listener-pid.") as temporary:
            root = Path(temporary)
            env_file = root / "kshift.env"
            listener = socket.socket()
            listener.bind(("127.0.0.1", 0))
            listener.listen()
            host, port = listener.getsockname()
            write_env(env_file, [f"KSHIFT_BIND_ADDR={host}:{port}"])
            try:
                result = run_helper(
                    "check-listener",
                    "--file",
                    str(env_file),
                    "--timeout",
                    "1",
                    "--pid",
                    str(os.getpid()),
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                payload = json.loads(result.stdout)
                self.assertEqual(payload["pid"], os.getpid())
                wrong_pid = os.getpid() + 1
                mismatch = run_helper(
                    "check-listener",
                    "--file",
                    str(env_file),
                    "--timeout",
                    "1",
                    "--pid",
                    str(wrong_pid),
                )
                self.assertEqual(mismatch.returncode, 2)
                self.assertIn("does not own a listener", mismatch.stderr)
            finally:
                listener.close()


class RenderConfigTests(unittest.TestCase):
    def render_plists(self, output: Path, *, allow_unencrypted: bool = False) -> None:
        command = [
            sys.executable,
            str(RENDER_HELPER),
            "plists",
            "--template-dir",
            str(ROOT / "ops" / "launchd"),
            "--output-dir",
            str(output),
            "--home",
            "/Library/Application Support/Kshift",
            "--log-dir",
            "/Library/Logs/Kshift",
            "--backup-dir",
            "/Library/Application Support/Kshift/backups",
            "--service-user",
            "svc-user",
            "--service-group",
            "svc-group",
            "--age-recipient-file",
            "/secure/a&<recipient>.txt",
            "--source-commit",
            "a" * 40,
            "--minimum-free-gib",
            "10.5",
        ]
        if allow_unencrypted:
            command.append("--allow-unencrypted-backup")
        result = subprocess.run(
            command, cwd=ROOT, text=True, capture_output=True, check=False
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_plists_are_xml_safe_and_use_service_group(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-plists.") as temporary:
            output = Path(temporary)
            self.render_plists(output)
            files = sorted(output.glob("*.plist"))
            self.assertEqual(len(files), 5)
            for path in files:
                payload = plistlib.loads(path.read_bytes())
                rendered = path.read_text(encoding="utf-8")
                self.assertNotIn("__KSHIFT_", rendered)
                self.assertEqual(payload["UserName"], "svc-user")
                self.assertEqual(payload["GroupName"], "svc-group")
                self.assertEqual(path.stat().st_mode & 0o777, 0o644)
            backup = plistlib.loads(
                (output / "com.wyz541.kshift.backup-4h.plist").read_bytes()
            )
            arguments = backup["ProgramArguments"]
            recipient_index = arguments.index("--age-recipient-file")
            self.assertEqual(arguments[recipient_index + 1], "/secure/a&<recipient>.txt")

    def test_unencrypted_backup_mode_matches_plist_arguments(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-plists-plain.") as temporary:
            output = Path(temporary)
            self.render_plists(output, allow_unencrypted=True)
            for name in (
                "com.wyz541.kshift.backup-4h.plist",
                "com.wyz541.kshift.backup-weekly.plist",
                "com.wyz541.kshift.backup-monthly.plist",
            ):
                payload = plistlib.loads((output / name).read_bytes())
                arguments = payload["ProgramArguments"]
                self.assertIn("--allow-unencrypted", arguments)
                self.assertNotIn("--age-recipient-file", arguments)

    def test_newsyslog_glob_flags_and_owner(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-newsyslog.") as temporary:
            output = Path(temporary) / "kshift.conf"
            result = subprocess.run(
                [
                    sys.executable,
                    str(RENDER_HELPER),
                    "newsyslog",
                    "--template",
                    str(ROOT / "ops" / "newsyslog" / "com.wyz541.kshift.conf"),
                    "--output",
                    str(output),
                    "--service-user",
                    "svc-user",
                    "--service-group",
                    "svc-group",
                ],
                cwd=ROOT,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            fields = next(
                line.split()
                for line in output.read_text(encoding="utf-8").splitlines()
                if line.strip() and not line.lstrip().startswith("#")
            )
            self.assertEqual(fields[0], "/Library/Logs/Kshift/*.log")
            self.assertEqual(fields[1], "svc-user:svc-group")
            self.assertEqual(fields[2], "640")
            self.assertEqual(fields[6], "GJN")

    def test_newsyslog_render_rejects_missing_glob_flag(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-newsyslog-invalid.") as temporary:
            root = Path(temporary)
            template = root / "invalid.conf"
            template.write_text(
                "/Library/Logs/Kshift/*.log __KSHIFT_SERVICE_USER__:__KSHIFT_SERVICE_GROUP__ 640 14 10240 * J\n",
                encoding="utf-8",
            )
            result = subprocess.run(
                [
                    sys.executable,
                    str(RENDER_HELPER),
                    "newsyslog",
                    "--template",
                    str(template),
                    "--output",
                    str(root / "output.conf"),
                    "--service-user",
                    "svc-user",
                    "--service-group",
                    "svc-group",
                ],
                cwd=ROOT,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(result.returncode, 2)
            self.assertIn("G, J and N", result.stderr)

    def test_install_uninstall_and_rollback_are_fail_closed(self) -> None:
        install = (ROOT / "deploy" / "install.sh").read_text(encoding="utf-8")
        rollback = (ROOT / "deploy" / "rollback.sh").read_text(encoding="utf-8")
        uninstall = (ROOT / "deploy" / "uninstall.sh").read_text(encoding="utf-8")
        self.assertIn('deploy_validate_newsyslog_config "$render_root/newsyslog.conf" || deploy_die', install)
        self.assertNotIn('deploy_validate_newsyslog_config "$render_root/newsyslog.conf" || true', install)
        self.assertIn('old_pid="$(restore_previous)" || deploy_die_status 71', rollback)
        self.assertIn('launchctl bootout "system/$label" || deploy_die', uninstall)
        self.assertIn('/usr/bin/sudo -n -u "$service_user" -- /usr/bin/env -i', (ROOT / "deploy" / "lib.sh").read_text())
        self.assertIn('system LaunchDaemon installation requires macOS', install)
        self.assertIn('system LaunchDaemon rollback requires macOS', rollback)
        self.assertIn('system LaunchDaemon uninstall requires macOS', uninstall)
        for marker in (
            'transaction_active=',
            'plists_installed=',
            'services_bootstrapped=',
            'newsyslog_installed=',
        ):
            self.assertIn(marker, install)
        self.assertIn('rc=70', install)
        self.assertIn('deploy_die_status 71', rollback)
        self.assertIn('partial-install recovery materials preserved', install)
        self.assertIn('transaction.py', install)
        for entrypoint in (install, rollback, uninstall):
            self.assertIn("PATH='/usr/bin:/bin:/usr/sbin:/sbin'", entrypoint)
        self.assertIn('--require-parent-owner', (ROOT / "deploy" / "lib.sh").read_text())
        self.assertIn('--require-parent-owner', (ROOT / "release" / "platform" / "build-server.sh").read_text())


class TransactionRecoveryTests(unittest.TestCase):
    def make_fixture(self, root: Path) -> tuple[list[str], dict[str, str]]:
        home = root / "home"
        (home / "versions" / "old").mkdir(parents=True)
        (home / "versions" / "new").mkdir(parents=True)
        (home / "versions" / "new" / "marker").write_text("new", encoding="utf-8")
        (home / "current").symlink_to("versions/new")
        (home / "etc").mkdir()
        (home / "etc" / "kshift.env").write_text("new", encoding="utf-8")
        (home / "etc" / "age-recipient.txt").write_text("new", encoding="utf-8")
        plist_root = root / "plists"
        plist_root.mkdir()
        old_plists = root / "old-plists"
        old_plists.mkdir()
        labels = ["com.wyz541.kshift.server", "com.wyz541.kshift.health"]
        for label in labels:
            (old_plists / f"{label}.plist").write_text("old", encoding="utf-8")
            (plist_root / f"{label}.plist").write_text("new", encoding="utf-8")
        old_env = root / "old-env"
        old_env.write_text("old", encoding="utf-8")
        old_age = root / "old-age"
        old_age.write_text("old", encoding="utf-8")
        old_newsyslog = root / "old-newsyslog"
        old_newsyslog.write_text("old", encoding="utf-8")
        newsyslog = root / "newsyslog.conf"
        newsyslog.write_text("new", encoding="utf-8")
        fake_launchctl = root / "bin" / "launchctl"
        fake_launchctl.parent.mkdir()
        fake_launchctl.write_text(
            """#!/bin/sh
printf '%s\\n' "$*" >> "$CALL_LOG"
case "$1" in
  print) exit 0 ;;
  bootout) [ ! -e "$BOOTOUT_FAIL" ] ;;
  bootstrap) [ ! -e "$BOOTSTRAP_FAIL" ] ;;
esac
""",
            encoding="utf-8",
        )
        fake_launchctl.chmod(0o755)
        return labels, {
            "home": str(home),
            "plist_root": str(plist_root),
            "old_plists": str(old_plists),
            "old_current": "versions/old",
            "old_env": str(old_env),
            "old_age": str(old_age),
            "old_newsyslog": str(old_newsyslog),
            "newsyslog": str(newsyslog),
            "target": str(home / "versions" / "new"),
            "launchctl": str(fake_launchctl),
        }

    def restore_command(self, fixture: dict[str, str], labels: list[str], state: str) -> list[str]:
        command = [
            sys.executable,
            str(TRANSACTION_HELPER),
            "restore",
            "--home",
            fixture["home"],
            "--plist-root",
            fixture["plist_root"],
            "--old-plist-dir",
            fixture["old_plists"],
            "--old-current",
            fixture["old_current"],
            "--old-env",
            fixture["old_env"],
            "--old-age",
            fixture["old_age"],
            "--old-newsyslog",
            fixture["old_newsyslog"],
            "--newsyslog",
            fixture["newsyslog"],
            "--target",
            fixture["target"],
            "--launchctl",
            fixture["launchctl"],
            "--state",
            state,
            "--original-exit-status",
            "1",
        ]
        for label in labels:
            command.extend(["--label", label])
        return command

    def test_restores_installation_transaction_and_reports_recovery_failure(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-transaction.") as temporary:
            root = Path(temporary)
            labels, fixture = self.make_fixture(root)
            state = "current_changed,env_installed,plists_installed,newsyslog_installed,services_bootstrapped"
            environment = os.environ.copy()
            environment["CALL_LOG"] = str(root / "calls.log")
            result = subprocess.run(
                self.restore_command(fixture, labels, state),
                cwd=ROOT,
                text=True,
                capture_output=True,
                env=environment,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            home = Path(fixture["home"])
            self.assertEqual(os.readlink(home / "current"), "versions/old")
            self.assertEqual((home / "etc" / "kshift.env").read_text(), "old")
            self.assertFalse((home / "versions" / "new").exists())
            self.assertEqual(
                (Path(fixture["plist_root"]) / "com.wyz541.kshift.server.plist").read_text(),
                "old",
            )
            self.assertEqual(Path(fixture["newsyslog"]).read_text(), "old")

            (root / "bootout.fail").write_text("", encoding="utf-8")
            environment["BOOTOUT_FAIL"] = str(root / "bootout.fail")
            failed = subprocess.run(
                self.restore_command(fixture, labels, state),
                cwd=ROOT,
                text=True,
                capture_output=True,
                env=environment,
            )
            self.assertEqual(failed.returncode, 70)
            self.assertIn("partial-install recovery FAILED", failed.stderr)
            self.assertIn("bootout", failed.stderr)
            self.assertEqual(os.readlink(home / "current"), "versions/old")

            (root / "bootout.fail").unlink()
            (root / "bootstrap.fail").write_text("", encoding="utf-8")
            environment["BOOTSTRAP_FAIL"] = str(root / "bootstrap.fail")
            failed_bootstrap = subprocess.run(
                self.restore_command(fixture, labels, state),
                cwd=ROOT,
                text=True,
                capture_output=True,
                env=environment,
            )
            self.assertEqual(failed_bootstrap.returncode, 70)
            self.assertIn("bootstrap restored", failed_bootstrap.stderr)


class StagedToolTests(unittest.TestCase):
    def test_staged_helpers_execute_from_isolated_root(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kshift-staged-tools.") as temporary:
            root = Path(temporary)
            tool_root = root / "tool"
            tool_root.mkdir()
            for helper in ("acl.py", "env_file.py", "log_files.py", "transaction.py"):
                shutil.copy2(ROOT / "deploy" / helper, tool_root / helper)
            env_dir = root / "env"; env_dir.mkdir(); env_dir.chmod(0o700)
            source = env_dir / "kshift.env"
            write_env(source, ["KSHIFT_TEST_VALUE=staged"])
            staged = root / "staged.env"
            stage_result = subprocess.run(
                [
                    sys.executable,
                    str(tool_root / "env_file.py"),
                    "stage",
                    "--source",
                    str(source),
                    "--output",
                    str(staged),
                ],
                cwd=root,
                text=True,
                capture_output=True,
            )
            self.assertEqual(stage_result.returncode, 0, stage_result.stderr)
            validate_result = subprocess.run(
                [
                    sys.executable,
                    str(tool_root / "env_file.py"),
                    "validate",
                    "--file",
                    str(staged),
                    "--require-parent-owner",
                ],
                cwd=root,
                text=True,
                capture_output=True,
            )
            self.assertEqual(validate_result.returncode, 0, validate_result.stderr)
            log_dir = root / "logs"; log_dir.mkdir(); log_dir.chmod(0o700)
            user = pwd.getpwuid(os.getuid()).pw_name
            group = grp.getgrgid(os.getgid()).gr_name
            log_result = subprocess.run(
                [
                    sys.executable,
                    str(tool_root / "log_files.py"),
                    "prepare",
                    "--directory",
                    str(log_dir),
                    "--owner",
                    user,
                    "--group",
                    group,
                ],
                cwd=root,
                text=True,
                capture_output=True,
            )
            self.assertEqual(log_result.returncode, 0, log_result.stderr)
            self.assertTrue((log_dir / "server.log").is_file())

    def test_install_and_rollback_stage_acl_helper(self) -> None:
        install = (ROOT / "deploy" / "install.sh").read_text(encoding="utf-8")
        rollback = (ROOT / "deploy" / "rollback.sh").read_text(encoding="utf-8")
        self.assertIn('"$script_dir/acl.py" "$tool_root/acl.py"', install)
        self.assertIn('"$script_dir/acl.py" "$tool_root/acl.py"', rollback)


if __name__ == "__main__":
    unittest.main()
