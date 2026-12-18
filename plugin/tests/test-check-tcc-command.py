#!/usr/bin/env python3
"""#817: run the call block of /check-tcc, as shipped, against a temporary home with a stub binary.

Locating the installs and running them is the binary's job (`--check-installs`, tested in Swift); this
file checks only that the command calls it the way the spec says.
"""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

PLUGIN = Path(__file__).resolve().parents[1]
COMMAND = PLUGIN / "commands/check-tcc.md"
MARKER = "che-apple-mail-mcp/check-installs/1"


def call_block() -> str:
    text = COMMAND.read_text(encoding="utf-8")
    start = "<!-- check-tcc-call:start -->"
    end = "<!-- check-tcc-call:end -->"
    if text.count(start) != 1 or text.count(end) != 1:
        raise AssertionError("the check-tcc call markers are not exactly one pair")
    body = text.split(start, 1)[1].split(end, 1)[0]
    blocks = re.findall(r"```bash\n(.*?)```", body, flags=re.S)
    if len(blocks) != 1:
        raise AssertionError("the check-tcc call is not exactly one ```bash block between its markers")
    return blocks[0]


class CheckTccCallTests(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name).resolve()

    def tearDown(self):
        self.tmp.cleanup()

    def run_call(self) -> str:
        env = {"HOME": str(self.home), "PATH": "/usr/bin:/bin"}
        done = subprocess.run(["/bin/bash", "-c", call_block()], env=env, capture_output=True, text=True,
                              timeout=60, input="secret line\n")
        self.assertEqual(done.returncode, 0, done.stderr)
        return done.stdout

    def stub(self, target: Path, capable: bool = True) -> Path:
        log = self.home / "calls.log"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("#!/bin/sh\n"
                          + (f"# {MARKER}\n" if capable else "# no marker\n")
                          + f"{{ printf '[%s]' \"$@\"; echo; }} >> \"{log}\"\n"
                          f"if read line; then echo \"stdin: $line\" >> \"{log}\"; fi\n"
                          "printf '{\"capability\": \"%s/%s\", \"installs\": [], \"search_failures\": []}\\n' "
                          "'che-apple-mail-mcp/check-installs' '1'\n", encoding="utf-8")  # split: only the comment carries the marker
        target.chmod(0o755)
        return log

    # spec-example: permission-check / The command passes both flags with stdin closed
    def test_the_command_passes_both_flags_with_stdin_closed(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP")
        out = self.run_call()
        self.assertEqual(log.read_text(encoding="utf-8").splitlines(), ["[--version][--check-installs]"])
        self.assertIn('"search_failures": []', out)

    # spec-example: permission-check / The command does not run a binary without the marker
    def test_the_command_does_not_run_a_binary_without_the_marker(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP", capable=False)
        (self.home / "bin" / ".CheAppleMailMCP.version").write_text("6.0.1\n", encoding="utf-8")
        out = self.run_call()
        self.assertFalse(log.exists())
        self.assertIn("check-tcc: needs-update:", out)

    # spec-example: permission-check / The command finds the marker across a read boundary
    def test_the_command_finds_the_marker_across_a_read_boundary(self):
        target = self.home / "bin" / "CheAppleMailMCP"
        log = self.stub(target)
        script = target.read_bytes()
        body = script.replace(f"# {MARKER}\n".encode(), b"")
        padding = b"#" + b"." * (1048576 - 5 - len(body) - 2) + b"\n#"
        target.write_bytes(body + padding + MARKER.encode() + b"\n")
        target.chmod(0o755)
        self.run_call()
        self.assertEqual(log.read_text(encoding="utf-8").splitlines(), ["[--version][--check-installs]"])

    def test_the_marker_in_the_call_is_the_binarys(self):
        source = (PLUGIN.parent / "Sources/CheAppleMailMCP/InstallCheck/InstallCapability.swift").read_text(encoding="utf-8")
        self.assertIn(f'static let marker = "{MARKER}"', source)
        self.assertIn(f"'{MARKER}'", call_block())

    def test_a_symlinked_binary_is_not_called(self):
        log = self.stub(self.home / "elsewhere" / "CheAppleMailMCP")
        (self.home / "bin").mkdir()
        (self.home / "bin" / "CheAppleMailMCP").symlink_to(self.home / "elsewhere" / "CheAppleMailMCP")
        out = self.run_call()
        self.assertFalse(log.exists())
        self.assertIn("check-tcc:", out)

    # spec-example: permission-check / A relative home runs nothing
    def test_a_relative_home_runs_nothing(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP")
        env = {"HOME": "relative-home", "PATH": "/usr/bin:/bin"}
        done = subprocess.run(["/bin/bash", "-c", call_block()], env=env, capture_output=True, text=True,
                              timeout=60, input="", cwd=str(self.home))
        self.assertIn("check-tcc: missing: HOME is not an absolute path", done.stdout)
        self.assertFalse(log.exists())

    def test_a_missing_binary_is_reported(self):
        self.assertIn("check-tcc:", self.run_call())

    # spec-example: permission-check / Command does not preapprove Bash
    def test_command_does_not_preapprove_bash(self):
        front = COMMAND.read_text(encoding="utf-8").split("---", 2)[1]
        allowed = [line for line in front.splitlines() if line.startswith("allowed-tools:")]
        self.assertEqual(len(allowed), 1, front)
        self.assertNotIn("Bash", allowed[0])

    def test_the_call_has_no_positional_placeholder(self):
        # Claude Code replaces $0, $1, ... with the command's arguments (#521).
        self.assertIsNone(re.search(r"\$(?:\d+|ARGUMENTS\[)", call_block()))


if __name__ == "__main__":
    unittest.main()
