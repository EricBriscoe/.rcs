from pathlib import Path
import shutil
import subprocess
import unittest


REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(
    shutil.which("rex") and subprocess.run(
        ["rex", "--autostart=false", "whoami"], capture_output=True).returncode == 0,
    "needs a running Rex server")
class OrchestratorTabsTests(unittest.TestCase):
    def test_watch_prints_tabs_whose_agent_stopped(self):
        result = subprocess.run(
            ["rex", "--autostart=false", "do", str(REPO / "tests/orchestrator_tabs.lua"),
             f"script={REPO / 'skills/rex-orchestrator/tabs.lua'}"],
            capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


@unittest.skipUnless(shutil.which("claude"), "needs Claude Code")
class OrchestratorPanelTests(unittest.TestCase):
    def test_panel(self):
        for command in ("validate", "test"):
            result = subprocess.run(
                ["claude", "plugin", command, str(REPO / "skills/rex-orchestrator/panel")],
                capture_output=True, text=True, timeout=60)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertNotIn("error TS", output)


if __name__ == "__main__":
    unittest.main()
