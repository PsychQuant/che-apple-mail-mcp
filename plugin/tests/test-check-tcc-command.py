#!/usr/bin/env python3
"""#817: run the locate-and-run recipe of /check-tcc, as shipped, against a temporary home.

The binaries are stubs: shell scripts that answer `--version`, print a fixed report for
`--print-tcc-path`, and record every argument list they are given. No real binary runs.
"""
from pathlib import Path
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
import unittest

PLUGIN = Path(__file__).resolve().parents[1]
COMMAND = PLUGIN / "commands/check-tcc.md"
EXTENSIONS = "Library/Application Support/Claude/Claude Extensions"
EXTENSION = "local.mcpb.che-cheng.che-apple-mail-mcp"


def recipe() -> str:
    text = COMMAND.read_text(encoding="utf-8")
    start = "<!-- check-tcc-recipe:start -->"
    end = "<!-- check-tcc-recipe:end -->"
    if text.count(start) != 1 or text.count(end) != 1:
        raise AssertionError("the check-tcc recipe markers are not exactly one pair")
    body = text.split(start, 1)[1].split(end, 1)[0]
    blocks = re.findall(r"```bash\n(.*?)```", body, flags=re.S)
    if len(blocks) != 1:
        raise AssertionError("the check-tcc recipe is not exactly one ```bash block between its markers")
    return blocks[0]


# The lines the recipe requires from a complete report: the binary prints each with two spaces before it.
REPORT = ("REPORT from {name}\\n"
          "Grants:\\n"
          "  Full Disk Access: granted [granted] — x.\\n"
          "  Automation (Mail): granted [granted] — x.\\n"
          "  Accessibility: granted [granted] — x.\\n"
          "Compose paths:\\n"
          "  Direct-write draft: available\\n"
          "  GUI compose: available\\n"
          "  open_mailto: available — needs no permission\\n")

STUB = """#!/bin/sh
printf '%s\\n' "$*" >> "{log}"
case "$1" in
  --version) printf '%s\\n' "{version}"; exit {version_status} ;;
  --print-tcc-path) printf '{report}' ;;
esac
"""


class CheckTccRecipeTests(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)

    def tearDown(self):
        for path in [Path(self.tmp.name), *Path(self.tmp.name).rglob("*")]:
            if path.is_dir() and not path.is_symlink():
                path.chmod(0o755)
        self.tmp.cleanup()

    def write_binary(self, directory: Path, name: str, version: str, version_status: int = 0,
                     report: str | None = None) -> Path:
        directory.mkdir(parents=True, exist_ok=True)
        binary = directory / "CheAppleMailMCP"
        log = self.home / f"{name}.log"
        text = STUB.format(log=log, version=version, version_status=version_status,
                           report=REPORT.format(name=name) if report is None else report)
        binary.write_text(text, encoding="utf-8")
        binary.chmod(0o755)
        return log

    def code_stub(self, version: str, version_status: int = 0, report: str | None = None) -> Path:
        return self.write_binary(self.home / "bin", "code", version, version_status, report)

    def desktop_root(self, directory: str = EXTENSION, manifest: object = None) -> Path:
        root = self.home / EXTENSIONS / directory
        root.mkdir(parents=True, exist_ok=True)
        data = {"name": "che-apple-mail-mcp"} if manifest is None else manifest
        (root / "manifest.json").write_text(json.dumps(data), encoding="utf-8")
        return root

    def desktop_stub(self, version: str, directory: str = EXTENSION, manifest: object = None,
                     name: str = "desktop") -> Path:
        root = self.desktop_root(directory, manifest)
        return self.write_binary(root / "server", name, version)

    def calls(self, log: Path) -> list[str]:
        return log.read_text(encoding="utf-8").splitlines() if log.exists() else []

    def run_recipe(self, timeout: int = 90) -> str:
        env = {"HOME": str(self.home), "PATH": "/usr/bin:/bin"}
        done = subprocess.run(["/bin/bash", "-c", recipe()], env=env, capture_output=True,
                              text=True, timeout=timeout, stdin=subprocess.DEVNULL)
        self.assertEqual(done.returncode, 0, done.stderr)
        return done.stdout

    # spec-example: permission-check / Both installs reported
    def test_both_installs_reported(self):
        self.desktop_stub("6.1.0")
        self.code_stub("6.1.0")
        out = self.run_recipe()
        self.assertIn("=== Claude Desktop (.mcpb)", out)
        self.assertIn("=== Claude Code (~/bin)", out)
        self.assertIn("REPORT from desktop", out)
        self.assertIn("REPORT from code", out)
        self.assertLess(out.index("=== Claude Desktop"), out.index("REPORT from desktop"))
        self.assertLess(out.index("=== Claude Code"), out.index("REPORT from code"))
        self.assertNotIn("run-failed", out)
        self.assertNotIn("no-install", out)
        self.assertEqual(out.count("version: 6.1.0"), 2, out)
        self.assertLess(out.index("version: 6.1.0"), out.index("REPORT from desktop"))

    # spec-example: permission-check / 6.0.0 is not run
    def test_old_binary_is_not_run(self):
        log = self.code_stub("6.0.0")
        out = self.run_recipe()
        self.assertIn("needs-update (version: 6.0.0)", out)
        self.assertEqual(self.calls(log), ["--version"])
        self.assertNotIn("REPORT from code", out)

    # spec-example: permission-check / Version printed then failure is not run
    def test_version_printed_then_failure_is_not_run(self):
        log = self.code_stub("6.1.0", version_status=3)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"])
        self.assertIn("needs-update", out)

    # spec-example: permission-check / Pre-release version is not run
    def test_pre_release_version_is_not_run(self):
        log = self.code_stub("6.1.0-rc.1")
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"], out)

    # spec-example: permission-check / Leading zero is not run
    def test_leading_zero_is_not_run(self):
        log = self.code_stub("6.01.0")
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"], out)

    # spec-example: permission-check / Long version output is not run
    def test_long_version_output_is_not_run(self):
        log = self.code_stub("6.1.0" + " " * 40)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"], out)

    # spec-example: permission-check / Standard error from --version is not accepted
    def test_standard_error_from_version_is_not_accepted(self):
        directory = self.home / "bin"
        directory.mkdir(parents=True)
        log = self.home / "code.log"
        binary = directory / "CheAppleMailMCP"
        binary.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"{log}\"\n"
                          "[ \"$1\" = --version ] && { echo 6.1.0; echo extra >&2; }\n", encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"])
        self.assertIn("needs-update", out)

    # spec-example: permission-check / Cancelled run leaves no helper
    def test_cancelled_run_leaves_no_helper(self):
        directory = self.home / "bin"
        directory.mkdir(parents=True)
        pid_file = self.home / "helper.pid"
        binary = directory / "CheAppleMailMCP"
        binary.write_text("#!/bin/sh\n"
                          f"sleep 60 &\necho $! > \"{pid_file}\"\nsleep 60\n", encoding="utf-8")
        binary.chmod(0o755)
        env = {"HOME": str(self.home), "PATH": "/usr/bin:/bin"}
        process = subprocess.Popen(["/bin/bash", "-c", recipe()], env=env, stdin=subprocess.DEVNULL,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        deadline = time.monotonic() + 8
        while not pid_file.exists() and time.monotonic() < deadline:
            time.sleep(0.1)
        self.assertTrue(pid_file.exists(), "the binary never started")
        time.sleep(0.3)
        os.killpg(process.pid, 15)
        process.communicate(timeout=20)
        pid = int(pid_file.read_text().strip())
        time.sleep(0.5)
        alive = subprocess.run(["/bin/kill", "-0", str(pid)], capture_output=True).returncode == 0
        if alive:
            os.kill(pid, 9)
        self.assertFalse(alive, "the helper outlived the cancelled recipe")

    # spec-example: permission-check / Replaced binary is not given the flag
    def test_replaced_binary_is_not_given_the_flag(self):
        directory = self.home / "bin"
        directory.mkdir(parents=True)
        log = self.home / "code.log"
        replacement = self.home / "replacement"
        replacement.write_text(f"#!/bin/sh\nprintf 'new %s\\n' \"$*\" >> \"{log}\"\n", encoding="utf-8")
        replacement.chmod(0o755)
        binary = directory / "CheAppleMailMCP"
        binary.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"{log}\"\n"
                          f"[ \"$1\" = --version ] && {{ echo 6.1.0; /bin/mv \"{replacement}\" \"{binary}\"; }}\n",
                          encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"])
        self.assertIn("changed", out)

    def test_versions_are_compared_by_number(self):
        cases = [("5.9.9", False), ("6.0.0", False), ("6.0.1", True), ("6.1.0", True), ("10.0.0", True),
                 ("6.10.0", True), ("7.0.0-beta.1", False), ("6.1.0+build", False), ("6.0.0-dev", False),
                 ("", False), ("garbage", False), ("6.1", False), ("6.1.0.1", False), ("v6.1.0", False),
                 ("6.1.0\n6.2.0", False), ("06.1.0", False), ("6.1.0 ", False)]
        for version, runs in cases:
            with self.subTest(version=version):
                shutil.rmtree(self.home / "bin", ignore_errors=True)
                log = self.code_stub(version)
                out = self.run_recipe()
                ran = "--print-tcc-path" in self.calls(log)
                log.unlink()
                self.assertEqual(ran, runs, out)

    def test_stdin_is_closed_for_the_binary(self):
        directory = self.home / "bin"
        directory.mkdir(parents=True)
        binary = directory / "CheAppleMailMCP"
        binary.write_text("#!/bin/sh\n"
                          "case \"$1\" in --version) echo 6.1.0 ;; "
                          "*) if read line; then echo \"STDIN: $line\"; else echo NO-STDIN; fi ;; esac\n",
                          encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertIn("NO-STDIN", out)
        self.assertNotIn("STDIN:", out)

    # spec-example: permission-check / Hanging helper does not stall the next install
    def test_hanging_helper_does_not_stall_the_next_install(self):
        root = self.desktop_root()
        (root / "server").mkdir()
        binary = root / "server" / "CheAppleMailMCP"
        binary.write_text("#!/bin/sh\n(sleep 60) &\nsleep 60\n", encoding="utf-8")
        binary.chmod(0o755)
        self.code_stub("6.1.0")
        started = time.monotonic()
        out = self.run_recipe(timeout=60)
        self.assertLess(time.monotonic() - started, 40, out)
        self.assertIn("needs-update (version: unreadable)", out)
        self.assertIn("REPORT from code", out)

    # spec-example: permission-check / Helper left by an exited leader is killed
    def test_helper_left_by_an_exited_leader_is_killed(self):
        directory = self.home / "bin"
        directory.mkdir(parents=True)
        pid_file = self.home / "helper.pid"
        binary = directory / "CheAppleMailMCP"
        binary.write_text("#!/bin/sh\n"
                          f"sleep 60 &\necho $! > \"{pid_file}\"\necho 6.0.0\nexit 0\n", encoding="utf-8")
        binary.chmod(0o755)
        self.run_recipe()
        pid = int(pid_file.read_text().strip())
        time.sleep(0.5)
        alive = subprocess.run(["/bin/kill", "-0", str(pid)], capture_output=True).returncode == 0
        if alive:
            os.kill(pid, 9)
        self.assertFalse(alive, "the helper outlived the supervisor")

    # spec-example: permission-check / Exit 0 without a report is run-failed
    def test_exit_0_without_a_report_is_run_failed(self):
        self.code_stub("6.1.0", report="")
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    # spec-example: permission-check / Labels without values are run-failed
    def test_labels_without_values_are_run_failed(self):
        labels = ("Grants:\\n  Full Disk Access:\\n  Automation (Mail):\\n  Accessibility:\\n"
                  "Compose paths:\\n  Direct-write draft:\\n  GUI compose:\\n  open_mailto:\\n")
        self.code_stub("6.1.0", report=labels)
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    def test_report_lines_on_standard_error_do_not_count(self):
        directory = self.home / "bin"
        directory.mkdir(parents=True)
        binary = directory / "CheAppleMailMCP"
        binary.write_text("#!/bin/sh\n[ \"$1\" = --version ] && { echo 6.1.0; exit 0; }\n"
                          f"printf '{REPORT.format(name='code')}' >&2\n", encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    def test_partial_report_is_run_failed(self):
        self.code_stub("6.1.0", report="  Full Disk Access: granted [granted] — x.\\n")
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    # spec-example: permission-check / Binary moved out of the extension is not given the flag
    def test_binary_moved_out_of_the_extension_is_not_given_the_flag(self):
        root = self.desktop_root()
        server = root / "server"
        server.mkdir()
        elsewhere = self.home / "elsewhere"
        elsewhere.mkdir()
        log = self.home / "desktop.log"
        binary = server / "CheAppleMailMCP"
        binary.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"{log}\"\n"
                          f"[ \"$1\" = --version ] && {{ echo 6.1.0; /bin/mv \"{binary}\" \"{elsewhere}/moved\"; "
                          f"/bin/ln -s \"{elsewhere}/moved\" \"{binary}\"; }}\n", encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"], out)
        self.assertIn("changed", out)

    # spec-example: permission-check / Claude Code binary turned into a symbolic link is not given the flag
    def test_claude_code_binary_turned_into_a_symlink_is_not_given_the_flag(self):
        directory = self.home / "bin"
        directory.mkdir()
        elsewhere = self.home / "elsewhere"
        elsewhere.mkdir()
        log = self.home / "code.log"
        binary = directory / "CheAppleMailMCP"
        binary.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"{log}\"\n"
                          f"[ \"$1\" = --version ] && {{ echo 6.1.0; /bin/mv \"{binary}\" \"{elsewhere}/moved\"; "
                          f"/bin/ln -s \"{elsewhere}/moved\" \"{binary}\"; }}\n", encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"], out)
        self.assertIn("changed", out)

    # spec-example: permission-check / Same-size rewrite is seen
    def test_same_size_rewrite_is_seen(self):
        directory = self.home / "bin"
        directory.mkdir()
        log = self.home / "code.log"
        binary = directory / "CheAppleMailMCP"
        binary.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"{log}\"\n"
                          f"[ \"$1\" = --version ] && {{ echo 6.1.0; printf 'B' | /bin/dd of=\"{binary}\" bs=1 seek=$(( $(/usr/bin/wc -c < \"{binary}\") - 2 )) conv=notrunc 2>/dev/null; }}\n"
                          "#AAAA\n", encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"], out)
        self.assertIn("changed", out)

    # spec-example: permission-check / Exit status 124 is not a timeout
    def test_exit_status_124_is_not_a_timeout(self):
        log = self.code_stub("6.1.0", version_status=124)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"])
        self.assertIn("--version exited 124", out)
        self.assertNotIn("timed out", out)

    # spec-example: permission-check / A 48 KiB report is read
    def test_a_48_kib_report_is_read(self):
        padding = ("x" * 1023 + "\\n") * 48
        self.code_stub("6.1.0", report=padding + REPORT.format(name="code"))
        out = self.run_recipe()
        self.assertNotIn("run-failed", out)
        self.assertIn("REPORT from code", out)

    # spec-example: permission-check / An 80 KiB report is cut
    def test_an_80_kib_report_is_cut(self):
        padding = ("x" * 1023 + "\\n") * 80
        self.code_stub("6.1.0", report=padding + REPORT.format(name="code"))
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    # spec-example: permission-check / Contradictory state and code are run-failed
    def test_contradictory_state_and_code_are_run_failed(self):
        self.code_stub("6.1.0", report=REPORT.format(name="code").replace("Accessibility: granted [granted]",
                                                                           "Accessibility: granted [denied]"))
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    def test_an_unknown_code_is_run_failed(self):
        self.code_stub("6.1.0", report=REPORT.format(name="code").replace("Full Disk Access: granted [granted]",
                                                                           "Full Disk Access: granted [bogus]"))
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    def test_a_grant_line_outside_its_section_does_not_count(self):
        report = ("Compose paths:\\n  Full Disk Access: granted [granted] — x.\\n"
                  "  Automation (Mail): granted [granted] — x.\\n  Accessibility: granted [granted] — x.\\n"
                  "  Direct-write draft: available\\n  GUI compose: available\\n  open_mailto: available\\n")
        self.code_stub("6.1.0", report=report)
        out = self.run_recipe()
        self.assertIn("run-failed", out)

    def test_the_result_lines_carry_the_validated_fields(self):
        self.code_stub("6.1.0")
        out = self.run_recipe()
        self.assertIn("result: Full Disk Access: granted [granted]", out)
        self.assertIn("result: open_mailto: available", out)
        self.assertIn("  | REPORT from code", out)

    # spec-example: permission-check / An unresolvable entry does not hide a valid extension
    def test_an_unresolvable_entry_does_not_hide_a_valid_extension(self):
        log = self.desktop_stub("6.1.0")
        (self.home / EXTENSIONS / "a.che-apple-mail-mcp").symlink_to(self.home / "missing" / "nowhere")
        out = self.run_recipe()
        self.assertIn("--print-tcc-path", self.calls(log), out)
        self.assertIn("search-failed", out)

    # spec-example: permission-check / Lookalike extension is not run
    def test_lookalike_extension_is_not_run(self):
        lookalike = self.desktop_stub("6.1.0", directory="local.mcpb.someone.che-apple-mail-mcp-tools",
                                      name="lookalike")
        other = self.desktop_stub("6.1.0", directory="local.mcpb.someone.che-apple-mail-mcp",
                                  manifest={"name": "something-else"}, name="other")
        out = self.run_recipe()
        self.assertEqual(self.calls(lookalike), [])
        self.assertEqual(self.calls(other), [])
        self.assertNotIn("=== Claude Desktop", out)

    def test_an_ancestor_with_the_name_does_not_widen_the_search(self):
        self.home = self.home / "che-apple-mail-mcp-home"
        log = self.desktop_stub("6.1.0", directory="local.mcpb.x.unrelated", manifest={"name": "unrelated"},
                                name="unrelated")
        self.run_recipe()
        self.assertEqual(self.calls(log), [])

    # spec-example: permission-check / Symlinked binary out of the extension is not run
    def test_symlinked_binary_out_of_the_extension_is_not_run(self):
        outside = self.write_binary(self.home / "elsewhere", "outside", "6.1.0")
        root = self.desktop_root()
        (root / "server").mkdir()
        (root / "server" / "CheAppleMailMCP").symlink_to(self.home / "elsewhere" / "CheAppleMailMCP")
        out = self.run_recipe()
        self.assertEqual(self.calls(outside), [])
        self.assertIn("outside the extension", out)

    def test_symlinked_server_folder_out_of_the_extension_is_not_run(self):
        outside = self.write_binary(self.home / "elsewhere", "outside", "6.1.0")
        root = self.desktop_root()
        (root / "server").symlink_to(self.home / "elsewhere")
        self.run_recipe()
        self.assertEqual(self.calls(outside), [])

    def test_symlinked_extension_folder_out_of_the_extensions_folder_is_not_run(self):
        real = self.home / "elsewhere" / EXTENSION
        real.mkdir(parents=True)
        (real / "manifest.json").write_text(json.dumps({"name": "che-apple-mail-mcp"}), encoding="utf-8")
        outside = self.write_binary(real / "server", "outside", "6.1.0")
        extensions = self.home / EXTENSIONS
        extensions.mkdir(parents=True)
        (extensions / EXTENSION).symlink_to(real)
        self.run_recipe()
        self.assertEqual(self.calls(outside), [])

    # spec-example: permission-check / Resolved path ending in a newline is run as checked
    def test_resolved_path_ending_in_a_newline_is_run_as_checked(self):
        outside = self.write_binary(self.home / "elsewhere", "outside", "6.1.0")
        root = self.desktop_root()
        server = root / "server"
        inside = self.write_binary(server, "inside", "6.1.0")
        (server / "CheAppleMailMCP").rename(server / "bin\n")
        (server / "bin").symlink_to(self.home / "elsewhere" / "CheAppleMailMCP")
        (server / "CheAppleMailMCP").symlink_to(server / "bin\n")
        out = self.run_recipe()
        self.assertEqual(self.calls(outside), [], out)
        self.assertIn("--version", self.calls(inside), out)
        self.assertIn("bin\\x0a", out)

    def test_a_large_manifest_is_still_read(self):
        # The shipped mcpb/manifest.json lists every tool and is over 64 KB.
        log = self.desktop_stub("6.1.0", manifest={"name": "che-apple-mail-mcp", "pad": "x" * 200_000})
        out = self.run_recipe()
        self.assertIn("--print-tcc-path", self.calls(log), out)

    # spec-example: permission-check / FIFO manifest does not stall the search
    def test_fifo_manifest_does_not_stall_the_search(self):
        root = self.home / EXTENSIONS / EXTENSION
        (root / "server").mkdir(parents=True)
        os.mkfifo(root / "manifest.json")
        self.write_binary(root / "server", "desktop", "6.1.0")
        self.code_stub("6.1.0")
        started = time.monotonic()
        out = self.run_recipe(timeout=60)
        self.assertLess(time.monotonic() - started, 30, out)
        self.assertIn("REPORT from code", out)

    # spec-example: permission-check / Manifest name with a trailing newline is not run
    def test_manifest_name_with_a_trailing_newline_is_not_run(self):
        log = self.desktop_stub("6.1.0", manifest={"name": "che-apple-mail-mcp\n"})
        self.run_recipe()
        self.assertEqual(self.calls(log), [])

    # spec-example: permission-check / Symlinked Claude Code binary is not run
    def test_symlinked_claude_code_binary_is_not_run(self):
        target = self.write_binary(self.home / "elsewhere", "target", "6.1.0")
        (self.home / "bin").mkdir()
        (self.home / "bin" / "CheAppleMailMCP").symlink_to(self.home / "elsewhere" / "CheAppleMailMCP")
        out = self.run_recipe()
        self.assertEqual(self.calls(target), [])
        self.assertIn("symbolic link", out)

    # spec-example: permission-check / Unreadable extensions directory is reported
    def test_unreadable_extensions_directory_is_reported(self):
        extensions = self.home / EXTENSIONS
        extensions.mkdir(parents=True)
        extensions.chmod(0o000)
        out = self.run_recipe()
        self.assertIn("search-failed", out)
        self.assertNotIn("no-install", out)

    # spec-example: permission-check / Untraversable ancestor is reported
    def test_untraversable_ancestor_is_reported(self):
        extensions = self.home / EXTENSIONS
        extensions.mkdir(parents=True)
        claude = extensions.parent
        claude.chmod(0o600)
        out = self.run_recipe()
        self.assertIn("search-failed", out)
        self.assertNotIn("no-install", out)

    # spec-example: permission-check / Readable but unsearchable extensions directory is reported
    def test_readable_but_unsearchable_extensions_directory_is_reported(self):
        self.desktop_stub("6.1.0")
        extensions = self.home / EXTENSIONS
        extensions.chmod(0o444)
        out = self.run_recipe()
        self.assertIn("search-failed", out)
        self.assertNotIn("no-install", out)

    # spec-example: permission-check / Empty home
    def test_empty_home(self):
        out = self.run_recipe()
        self.assertIn("status: no-install", out)
        self.assertNotIn("===", out)

    # spec-example: permission-check / Command does not preapprove Bash
    def test_command_does_not_preapprove_bash(self):
        text = COMMAND.read_text(encoding="utf-8")
        front = text.split("---", 2)[1]
        allowed = [line for line in front.splitlines() if line.startswith("allowed-tools:")]
        self.assertEqual(len(allowed), 1, front)
        self.assertNotIn("Bash", allowed[0])

    def test_the_recipe_has_no_positional_placeholder(self):
        # Claude Code replaces $0, $1, ... with the command's arguments (#521).
        self.assertIsNone(re.search(r"\$(?:\d+|ARGUMENTS\[)", recipe()))


if __name__ == "__main__":
    unittest.main()
