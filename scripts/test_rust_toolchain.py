#!/usr/bin/env python3

import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest

from check_rust_toolchain import violations


class ToolchainTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "scripts").mkdir()
        self.wrapper = self.root / "scripts/rust-toolchain.sh"
        shutil.copyfile(Path(__file__).with_name("rust-toolchain.sh"), self.wrapper)
        self.pin = self.root / "rust-toolchain.toml"
        self.pin.write_text('[toolchain]\n  channel = "2.3.4" # test pin\n', encoding="utf-8")

    def script(self, path, body):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/sh\nset -eu\n" + body, encoding="utf-8")
        path.chmod(0o755)

    def wrapper_run(self, *args, **env):
        return subprocess.run(
            ["bash", str(self.wrapper), *args],
            cwd=self.root / "scripts",  # The pin is discovered relative to the script.
            env={**os.environ, **env},
            check=False, capture_output=True, text=True,
        )

    def test_static_guard_flags_compiler_selectors_but_not_release_channels(self):
        (self.root / "Makefile").write_text("RUST_BIN := ~/.rustup/toolchains/stable-aarch64/bin\n")
        (self.root / "scripts/build.sh").write_text(
            "KSHIFT_CHANNEL=stable\nexport RUSTUP_TOOLCHAIN='stable'\ncargo +stable test\n"
        )
        workflow = self.root / ".github/workflows/build.yml"
        workflow.parent.mkdir(parents=True)
        workflow.write_text(
            "channel: stable\nuses: dtolnay/rust-toolchain@stable\n  toolchain: 1.99.1\n"
            "uses: dtolnay/rust-toolchain@683b588c487a69d01f6c6ddf40f036ff682cc2c8\n"
            "  toolchain: ${{ steps.toolchain.outputs.channel }}\n"
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [[".github/workflows/build.yml", "2"], [".github/workflows/build.yml", "3"],
             ["Makefile", "1"], ["scripts/build.sh", "2"], ["scripts/build.sh", "3"]],
        )

    def test_resolve_exact_pin_even_with_other_toolchain_on_path(self):
        tools = self.root / "runner-bin"
        toolchain = self.root / "custom toolchain" / "bin"
        self.script(tools / "rustup", '[ "$*" = "which --toolchain 2.3.4 rustc" ]\nprintf "%s\\n" "$TEST_RUSTC"\n')
        self.script(tools / "cargo", 'exit 99\n')
        self.script(toolchain / "cargo", 'printf "%s %s\\n" "$RUSTUP_TOOLCHAIN" "$*"\n')
        self.script(toolchain / "rustc", 'exit 0\n')
        result = self.wrapper_run(
            "run", "cargo", "--version", RUSTUP_TOOLCHAIN="stable",
            PATH=f"{tools}{os.pathsep}{os.environ['PATH']}", TEST_RUSTC=str(toolchain / "rustc"),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "2.3.4 --version\n")

    def test_missing_pin_does_not_fall_back_to_other_cargo(self):
        tools = self.root / "runner-bin"
        self.script(tools / "rustup", 'exit 1\n')
        self.script(tools / "cargo", 'echo unexpected cargo\n')
        result = self.wrapper_run("run", "cargo", PATH=f"{tools}{os.pathsep}{os.environ['PATH']}")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("rustup toolchain install 2.3.4", result.stderr)

    def test_reject_moving_or_duplicate_pin(self):
        for lines in ('channel = "stable"\n', 'channel = "2.3.4"\nchannel = "2.3.5"\n'):
            with self.subTest(lines=lines):
                self.pin.write_text(f"[toolchain]\n{lines}")
                result = self.wrapper_run("channel")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Expected one exact Rust version", result.stderr)


if __name__ == "__main__":
    unittest.main()
