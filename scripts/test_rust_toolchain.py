#!/usr/bin/env python3

from http.server import BaseHTTPRequestHandler, HTTPServer
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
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
            [shutil.which("bash"), str(self.wrapper), *args],
            cwd=self.root / "scripts",  # The pin is discovered relative to the script.
            env={key: value for key, value in {**os.environ, **env}.items() if value is not None},
            check=False, capture_output=True, text=True, timeout=15,
        )

    def test_static_guard_flags_compiler_selectors_but_not_release_channels(self):
        (self.root / "Makefile").write_text("RUST_BIN := ~/.rustup/toolchains/stable-aarch64/bin\n")
        (self.root / "scripts/build.sh").write_text(
            "KSHIFT_CHANNEL=stable\nexport RUSTUP_TOOLCHAIN='stable'\ncargo +stable test\n"
        )
        workflow = self.root / ".github/workflows/build.yml"
        workflow.parent.mkdir(parents=True)
        workflow.write_text(
            "channel: stable\nunpinned: {uses: dtolnay/rust-toolchain@stable}\nlegacy: {toolchain: 1.99.1}\n"
            "pinned: {uses: dtolnay/rust-toolchain@683b588c487a69d01f6c6ddf40f036ff682cc2c8}\n"
            "source:\n"
            "  toolchain: ${{ steps.toolchain.outputs.channel }}\n"
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [[".github/workflows/build.yml", "2"], [".github/workflows/build.yml", "3"],
             ["Makefile", "1"], ["scripts/build.sh", "2"], ["scripts/build.sh", "3"]],
        )

    def test_static_guard_covers_inline_dict_relative_path_and_which_not_comments(self):
        project = self.root / "project.yml"
        project.write_text(
            'options: {"RUSTUP_TOOLCHAIN": "stable"}\n'
            'preview: {"KSHIFT_CHANNEL": "stable"}\n'
            'pinned: {"RUSTUP_TOOLCHAIN": "${{ steps.toolchain.outputs.channel }}"}\n'
            'script: |\n'
            '  echo ok # cargo +stable build\n'
            '  # PATH=toolchains/stable-aarch64/bin:$PATH\n'
            '  PATH=toolchains/stable-aarch64/bin:$PATH\n'
            '  rustup which --toolchain stable rustc\n'
            '  rustup which --toolchain="stable" rustc\n'
            '  rustup which --toolchain "$channel" rustc # rustup which --toolchain stable rustc\n'
            '  echo "#"; rustup which --toolchain stable rustc\n'
            '  echo ok;# rustup which --toolchain stable rustc\n'
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["project.yml", number] for number in ("1", "7", "8", "9", "11")],
        )

    def test_static_guard_covers_option_order_and_continuations(self):
        (self.root / "scripts/build.sh").write_text(
            'rustup which rustc --toolchain stable\n'
            'rustup which "rustc" --toolchain=stable\n'
            'rustup which rustc --toolchain \\\n'
            '    stable\n'
            'rustup which --toolchain \\\n'
            '    "$channel" rustc\n'
            'rustup which "$binary" \\\n'
            '    --toolchain \\\n'
            '    stable\n'
        )
        (self.root / "project.yml").write_text(
            'env:\n'
            '  RUSTUP_TOOLCHAIN: # set by build configuration\n'
            '    # read the next value\n'
            '    stable\n'
            'other:\n'
            '  KSHIFT_CHANNEL:\n'
            '    stable\n'
            'pinned:\n'
            '  RUSTUP_TOOLCHAIN:\n'
            '    ${{ steps.toolchain.outputs.channel }}\n'
            'unset:\n'
            '  RUSTUP_TOOLCHAIN:\n'
            '  stable: release\n'
            'block:\n'
            '  "RUSTUP_TOOLCHAIN": >-\n'
            '    "stable"\n'
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["project.yml", "2"], ["project.yml", "15"], ["scripts/build.sh", "1"],
             ["scripts/build.sh", "2"], ["scripts/build.sh", "3"], ["scripts/build.sh", "7"]],
        )

    def test_static_guard_ignores_powershell_block_comments_and_diagnostic_text(self):
        (self.root / "scripts/build.ps1").write_text(
            '<#\n'
            '  cargo +stable build\n'
            '  $env:RUSTUP_TOOLCHAIN="stable"\n'
            '#> Write-Warning "Do not run cargo +stable build"\n'
            'Write-Host "<#"; cargo +stable build\n'
            '<# cargo +stable #> $env:RUSTUP_TOOLCHAIN="stable"\n'
        )
        (self.root / "Makefile").write_text(
            '$(warning Do not use `cargo +stable`)\n'
            '$(info $(shell cargo +stable --version))\n'
        )
        (self.root / "project.yml").write_text(
            'steps:\n'
            '  - run: echo "::warning::do not use cargo +stable"\n'
            '  - shell: pwsh\n'
            '    run: |\n'
            '      <# cargo +stable #>\n'
            '      Write-Warning "do not use cargo +stable"\n'
            '      <# ignore #> cargo +stable --version\n'
            '      Write-Warning "do not use ``cargo +stable``"\n'
        )
        (self.root / "scripts/build.sh").write_text(
            'echo \'Do not use `cargo +stable`\'\n'
            'printf "%s\\n" "do not use cargo +stable; use the pin" >&2\n'
            'print("do not use cargo +stable")\n'
            'echo cargo +stable is unsupported; cargo +stable build\n'
            'echo "$(cargo +stable --version)"\n'
            'echo "$(date) Do not use cargo +stable"\n'
            'PATH=toolchains/stable-aarch64/bin:$PATH echo ok\n'
            'if true; then echo "do not use cargo +stable"; fi\n'
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["Makefile", "2"], ["project.yml", "7"], ["scripts/build.ps1", "5"], ["scripts/build.ps1", "6"],
             ["scripts/build.sh", "4"], ["scripts/build.sh", "5"], ["scripts/build.sh", "7"]],
        )

    def test_static_guard_distinguishes_powershell_expression_and_escaped_output(self):
        (self.root / "scripts/probe.ps1").write_text(
            'Write-Warning (cargo +stable --version)\n'
            'Write-Warning "(cargo +stable --version)"\n'
            'Write-Warning "actual: $(cargo +stable --version)"\n'
            'Write-Warning "literal: `$(cargo +stable --version)"\n'
            'Write-Warning literal:`$(cargo +stable --version)\n'
            "& 'cargo' +stable --version\n"
            "Write-Warning \"& 'cargo' +stable --version\"\n"
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["scripts/probe.ps1", number] for number in ("1", "3", "5", "6")],
        )

    def test_static_guard_distinguishes_bash_nested_execution_from_printed_text(self):
        (self.root / "scripts/probe.sh").write_text(
            'printf \'%s\\n\' "$(cargo +stable --version $(printf %s --verbose))"\n'
            'printf \'%s\\n\' "$(printf %s \'cargo +stable --version\')"\n'
            'printf \'%s\\n\' "$(printf %s \"$(cargo +stable --version)\")"\n'
            'printf \'%s\\n\' "literal: \\$(cargo +stable --version)"\n'
            'printf \'%s\\n\' literal:\\$(cargo +stable --version)\n'
            '"cargo" +stable --version\n'
            'printf \'%s\\n\' \'"cargo" +stable --version\'\n'
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["scripts/probe.sh", number] for number in ("1", "3", "6")],
        )

    def test_reviewed_execution_and_escaping_cases_keep_source_lines(self):
        workflow = self.root / ".github/workflows/toolchain.yml"
        workflow.parent.mkdir(parents=True)
        workflow.write_text(
            'steps:\n'
            '  - shell: pwsh\n'
            '    run: |\n'
            '      Write-Warning (cargo +stable --version)\n'
            '      Write-Warning "literal: `$(cargo +stable --version)"\n'
            "      & 'cargo' +stable --version\n"
            '  - shell: bash\n'
            '    run: |\n'
            '      printf \'%s\\n\' "$(cargo +stable --version $(printf %s --verbose))"\n'
            '      "cargo" +stable --version\n'
            '  - shell: pwsh\n'
            '    run: |\n'
            '      cargo `\n'
            '        +stable --version\n'
            '  - shell: bash\n'
            '    run: >-\n'
            '      cargo +stable --version\n',
            encoding="utf-8",
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [['.github/workflows/toolchain.yml', number] for number in ("4", "6", "9", "10", "13", "17")],
        )

    def test_static_guard_decodes_yaml_run_scalars_using_the_step_shell(self):
        (self.root / "project.yml").write_text(
            'steps:\n'
            '  - run: |\n'
            '      cargo `\n'
            '        +stable --version\n'
            '    shell: pwsh\n'
            '  - shell: pwsh\n'
            '    run: |\n'
            '      Write-Warning "literal: `$(cargo +stable --version)"\n'
            '      cargo `\n'
            '        --version\n'
            '  - shell: bash\n'
            '    run: >-\n'
            '      cargo\n'
            '      +stable --version\n'
            '  - shell: bash\n'
            '    run: >-\n'
            '      echo\n'
            '      cargo +stable --version\n'
            '  - shell: bash\n'
            '    run: |\n'
            '      cargo\n'
            '      +stable --version\n'
            '  - shell: bash\n'
            '    run: >-\n'
            '      cargo\n'
            '\n'
            '      +stable --version\n'
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["project.yml", number] for number in ("3", "13")],
        )

    def test_static_guard_tracks_nested_comments_and_make_shell_calls(self):
        (self.root / "scripts/nested.sh").write_text(
            'printf \'%s\\n\' "$(printf \'%s\' "tag # literal"; cargo +stable --version)"\n'
            'set -- cargo +stable --version\n'
            'env WORKSPACE=/tmp cargo +stable --version\n'
            'printf \'%s\\n\' "tag # literal"; cargo +stable --version\n',
            encoding="utf-8",
        )
        (self.root / "Makefile").write_text(
            '$(info $(shell cargo +stable $(CARGO_FLAGS)))\n'
            '$(info literal cargo +stable --version)\n',
            encoding="utf-8",
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["Makefile", "1"], ["scripts/nested.sh", "1"], ["scripts/nested.sh", "3"],
             ["scripts/nested.sh", "4"]],
        )

    def test_static_guard_keeps_multiline_quote_state_across_lines(self):
        (self.root / "scripts/multiline.sh").write_text(
            'printf \'%s\\n\' \'tag\n'
            'cargo +stable --version\n'
            'literal\'\n'
            'echo "tag\n'
            'cargo +stable --version\n'
            'literal"\n'
            'echo "tag\n'
            '$(cargo +stable --version) literal"\n',
            encoding="utf-8",
        )
        (self.root / "project.yml").write_text(
            'steps:\n'
            '  - shell: pwsh\n'
            '    run: |\n'
            "      $warning = @'\n"
            '      cargo +stable --version\n'
            "      '@\n"
            '      cargo +stable --version\n',
            encoding="utf-8",
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["project.yml", "7"], ["scripts/multiline.sh", "8"]],
        )

    def test_powershell_here_strings_only_expand_double_quoted_substitutions(self):
        (self.root / "project.yml").write_text(
            'steps:\n'
            '  - shell: pwsh\n'
            '    run: |\n'
            "      $single = @'\n"
            '      cargo +stable --version\n'
            "      '@\n"
            '      $double = @"\n'
            '      $(cargo +stable --version)\n'
            '      "@\n'
            '      $escaped = @"\n'
            '      `$(cargo +stable --version)\n'
            '      "@\n'
            '      cargo +stable --version\n',
            encoding="utf-8",
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["project.yml", number] for number in ("8", "13")],
        )

    def test_static_guard_checks_declarations_and_leading_redirections(self):
        (self.root / "scripts/probe.sh").write_text(
            'local -x RUSTUP_TOOLCHAIN=stable\n'
            'declare -x RUSTUP_TOOLCHAIN=stable\n'
            'typeset -x RUSTUP_TOOLCHAIN=stable\n'
            'local cargo_bin="${CARGO_BIN:-$HOME/.rustup/toolchains/stable-aarch64/bin/cargo}"\n'
            '"$cargo_bin" +stable --version\n'
            '>/dev/null cargo +stable --version\n'
            '> /dev/null cargo +stable --version\n'
            'set -- cargo +stable --version\n',
            encoding="utf-8",
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["scripts/probe.sh", number] for number in ("1", "2", "3", "4", "6", "7")],
        )

    def test_makefile_logical_lines_and_comment_contexts(self):
        (self.root / "Makefile").write_text(
            '$(info literal) # $(shell cargo +stable --version)\n'
            '$(info $(shell cargo \\\n'
            '  +stable $(CARGO_FLAGS)))\n'
            'recipe:\n'
            '\tcargo \\\n'
            '\t\t+stable --version\n'
            '\techo literal # $(shell cargo +stable --version)\n'
            '\techo literal # cargo +stable --version\n'
            '\tprintf \'%s\' \\#; cargo +stable --version\n',
            encoding="utf-8",
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["Makefile", number] for number in ("2", "5", "7", "9")],
        )

    def test_makefile_continuation_and_recipe_expansion_semantics(self):
        (self.root / "Makefile").write_text(
            '$(info $(shell cargo\\\n'
            '+stable --version))\n'
            '# comment \\\n'
            '$(info $(shell cargo +stable --version))\n'
            'recipe:\n'
            '\t@echo literal # $(shell cargo +stable --version)\n'
            '\t# cargo +stable --version\n'
            '\t@echo literal # cargo +stable --version\n'
            '\tcargo \\\n'
            '\t\t+stable --version\n',
            encoding="utf-8",
        )
        self.assertEqual(
            [line.split(":", 2)[:2] for line in violations(self.root)],
            [["Makefile", number] for number in ("1", "6", "9")],
        )

    def test_runs_via_rustup_and_binds_rustc_even_with_ambient_overrides(self):
        tools = self.root / "runner-bin"
        toolchain = self.root / "custom toolchain" / "bin"
        self.script(
            tools / "rustup",
            '[ "$RUSTUP_AUTO_INSTALL" = 0 ]\n'
            'case "$1" in\n'
            '  which) [ "$*" = "which --toolchain 2.3.4 rustc" ]; printf "%s\\n" "$TEST_RUSTC" ;;\n'
            '  run) [ "$2" = 2.3.4 ]; shift 2; export TEST_VIA_RUSTUP=1; exec "$@" ;;\n'
            '  *) exit 98 ;;\n'
            'esac\n',
        )
        self.script(tools / "cargo", 'exit 99\n')
        self.script(
            toolchain / "cargo",
            '[ "$TEST_VIA_RUSTUP" = 1 ] && [ "$RUSTC" = "$TEST_RUSTC" ]\n'
            'printf "<%s>\\n" "$@"\n',
        )
        self.script(toolchain / "rustc", 'exit 0\n')
        result = self.wrapper_run(
            "run", "cargo", "test", "name with spaces",
            RUSTUP_TOOLCHAIN="stable", RUSTC="external-rustc", RUSTUP_AUTO_INSTALL="1",
            PATH=f"{tools}{os.pathsep}{os.environ['PATH']}", TEST_RUSTC=str(toolchain / "rustc"),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "<test>\n<name with spaces>\n")

    def test_missing_pin_does_not_fall_back_to_other_cargo(self):
        tools = self.root / "runner-bin"
        self.script(tools / "rustup", 'exit 1\n')
        self.script(tools / "cargo", 'echo unexpected cargo\n')
        result = self.wrapper_run("run", "cargo", PATH=f"{tools}{os.pathsep}{os.environ['PATH']}")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("rustup toolchain install 2.3.4", result.stderr)

    @unittest.skipUnless(shutil.which("rustup"), "requires real rustup")
    def test_missing_toolchain_does_not_contact_download_server(self):
        requests = []

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                requests.append(self.path)
                self.send_error(404)

            do_HEAD = do_GET

            def log_message(self, *_):
                pass

        with HTTPServer(("127.0.0.1", 0), Handler) as server:
            thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05})
            thread.start()
            try:
                mirror = f"http://127.0.0.1:{server.server_port}"
                result = self.wrapper_run(
                    "run", "cargo", "--version", RUSTUP_HOME=str(self.root / "empty-rustup-home"),
                    RUSTUP_AUTO_INSTALL="1", RUSTUP_DIST_SERVER=mirror, RUSTUP_UPDATE_ROOT=mirror,
                    NO_PROXY="127.0.0.1", no_proxy="127.0.0.1",
                )
            finally:
                server.shutdown()
                thread.join()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("rustup toolchain install 2.3.4", result.stderr)
        self.assertEqual(requests, [])

    def test_restricted_path_without_home_has_a_diagnostic(self):
        tools = self.root / "runner-bin"
        tools.mkdir()
        for command in ("dirname", "sed"):
            (tools / command).symlink_to(shutil.which(command))
        result = self.wrapper_run(
            "run", "cargo", "--version", PATH=str(tools), HOME=None,
            RUSTUP_HOME=str(self.root / "empty-rustup-home"),
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertRegex(result.stderr, r"rustup is required|Cannot resolve pinned Rust 2\.3\.4")
        self.assertNotIn("unbound variable", result.stderr)

    def test_reject_moving_or_duplicate_pin(self):
        for lines in ('channel = "stable"\n', 'channel = "2.3.4"\nchannel = "2.3.5"\n'):
            with self.subTest(lines=lines):
                self.pin.write_text(f"[toolchain]\n{lines}")
                result = self.wrapper_run("channel")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Expected one exact Rust version", result.stderr)


if __name__ == "__main__":
    unittest.main()
