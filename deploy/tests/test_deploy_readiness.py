from __future__ import annotations

import json
import os
import plistlib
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
        self.assertIn('old_pid="$(restore_previous)" || deploy_die', rollback)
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


if __name__ == "__main__":
    unittest.main()
