import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[1]
INSTALL = REPO / "rex/tab-tidy/install.sh"


class TabTidyInstallTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="rcs-tab-tidy-")
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name).resolve()
        self.home = root / "home"
        self.home.mkdir()
        self.bin = root / "bin with spaces"
        self.bin.mkdir()
        self.log = root / "launchctl.log"
        self.env = dict(os.environ, HOME=str(self.home), PATH=f"{self.bin}:/usr/bin:/bin",
                        TEST_LOG=str(self.log))
        self.env.pop("XDG_STATE_HOME", None)
        self.stub("launchctl", 'printf "%s\\n" "$*" >> "$TEST_LOG"; [ "$1" != print ] || exit "${PRINT_EXIT:-1}"')

    def stub(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def run_install(self, *args):
        return subprocess.run(["/bin/bash", str(INSTALL), *args], env=self.env,
                              capture_output=True, text=True, timeout=30)

    def plist(self):
        return self.home / "Library/LaunchAgents/com.eric.rex-tab-tidy.plist"

    def test_skips_without_rex_or_claude(self):
        result = self.run_install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("skipping", result.stderr)
        self.assertFalse(self.plist().exists())

    def test_installs_agent_and_is_idempotent(self):
        self.stub("rex", "exit 0")
        self.stub("claude", "exit 0")
        result = self.run_install()
        self.assertEqual(result.returncode, 0, result.stderr)
        data = plistlib.loads(self.plist().read_bytes())
        self.assertEqual(data["ProgramArguments"], [
            str(self.bin / "rex"), "--autostart=false", "do",
            str(REPO / "rex/tab-tidy/tab-tidy.lua"), "--all", f"dir={REPO / 'rex/tab-tidy'}",
        ])
        self.assertTrue(data["EnvironmentVariables"]["PATH"].startswith(f"{self.bin}:"))
        self.assertTrue(data["KeepAlive"])
        self.assertIn("bootstrap", self.log.read_text())

        # Unchanged plist and a loaded job: nothing is reloaded.
        self.log.write_text("")
        self.env["PRINT_EXIT"] = "0"
        result = self.run_install()
        self.assertIn("already installed", result.stdout)
        self.assertNotIn("bootstrap", self.log.read_text())

    def test_uninstall_removes_agent(self):
        self.stub("rex", "exit 0")
        self.stub("claude", "exit 0")
        self.run_install()
        result = self.run_install("--uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.plist().exists())
        self.assertIn("bootout", self.log.read_text())


if __name__ == "__main__":
    unittest.main()
