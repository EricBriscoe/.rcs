import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[1]
INSTALL = REPO / "rex/tab-tidy/install.sh"
TIDY = REPO / "rex/tab-tidy/tidy.sh"
BADGES = REPO / "rex/tab-tidy/badges.sh"
PR_STATUS = REPO / "rex/tab-tidy/pr-status.sh"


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

        # Unchanged plist and a loaded job: only restarted, to load the current script.
        self.log.write_text("")
        self.env["PRINT_EXIT"] = "0"
        result = self.run_install()
        self.assertIn("already installed", result.stdout)
        self.assertNotIn("bootstrap", self.log.read_text())
        self.assertIn("kickstart -k", self.log.read_text())

    def test_uninstall_removes_agent(self):
        self.stub("rex", "exit 0")
        self.stub("claude", "exit 0")
        self.run_install()
        result = self.run_install("--uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.plist().exists())
        self.assertIn("bootout", self.log.read_text())


class TabTidyBadgesTests(unittest.TestCase):
    def test_badges_replace_old_emoji_with_each_prs_status(self):
        with tempfile.TemporaryDirectory(prefix="rcs-tab-badges-") as temp:
            root = Path(temp)
            checkout = root / "checkout"
            subprocess.run(["git", "init", "-q", "-b", "feature", str(checkout)], check=True)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            windows = {"windows": [
                {"window_id": "w1", "label": "📝⚠️ old name", "layers": [{"blocks": [
                    {"block_id": "b1", "flavor": "com.superlogical.terminal.shell"},
                    {"block_id": "b2", "flavor": "com.superlogical.terminal.shell"}]}]},
                {"window_id": "w2", "label": "🏃✅ on main", "layers": [{"blocks": [
                    {"block_id": "b3", "flavor": "com.superlogical.terminal.shell"}]}]},
            ]}
            pr = {"number": 7, "title": "T", "url": "https://x/pull/7", "state": "OPEN",
                  "isDraft": False, "mergeable": "MERGEABLE", "mergeStateStatus": "CLEAN",
                  "reviewDecision": "APPROVED", "statusCheckRollup": [{"conclusion": "SUCCESS"}]}
            (root / "windows.json").write_text(json.dumps(windows))
            (root / "pr.json").write_text(json.dumps(pr))
            stubs = {
                # b1 and b2 share the PR's checkout; b3 sits outside any repository.
                "rex": f"""case "$1 $2" in
  "window ls") cat {root}/windows.json ;;
  "block call") [ "$4" = b3 ] && d={root} || d={checkout}; printf '{{"foreground":{{"cwd":"%s"}}}}' "$d" ;;
  "window rename") printf '%s\\n' "$*" >> {root}/renames ;;
esac""",
                "gh": f'while [ "$1" != --jq ]; do shift; done; jq -r "$2" {root}/pr.json',
            }
            for name, body in stubs.items():
                (bin_dir / name).write_text("#!/bin/bash\n" + body + "\n")
                (bin_dir / name).chmod(0o755)
            env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}")
            result = subprocess.run(["/bin/bash", str(BADGES), "s1"], env=env,
                                    capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((root / "renames").read_text().splitlines(), [
                "window rename -s s1 w1 ✅ old name",
                "window rename -s s1 w2 🏃 on main",
            ])


class TabTidyPrStatusTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="rcs-tab-pr-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.checkout = self.root / "checkout"
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        process = {"foreground": {"pid": 42, "cwd": str(self.checkout)}}
        (self.root / "process.json").write_text(json.dumps(process))
        stubs = {
            "rex": f"cat {self.root}/process.json",
            # `gh pr view [URL]`: the URL's last part, or "branch", names the PR's file.
            "gh": f"""case "$3" in --*) pr=branch ;; *) pr="${{3##*/}}" ;; esac
while [ "$1" != --jq ]; do shift; done
[ -f {self.root}/$pr.json ] && jq -r "$2" {self.root}/$pr.json""",
        }
        for name, body in stubs.items():
            (bin_dir / name).write_text("#!/bin/bash\n" + body + "\n")
            (bin_dir / name).chmod(0o755)
        self.env = dict(os.environ, HOME=str(self.root), PATH=f"{bin_dir}:{os.environ['PATH']}")

    def checkout_branch(self, branch):
        subprocess.run(["git", "init", "-q", "-b", branch, str(self.checkout)], check=True)

    def pr(self, name, number, **fields):
        pr = {"number": number, "title": "T", "url": f"https://x/pull/{number}", "state": "OPEN",
              "isDraft": False, "mergeable": "MERGEABLE", "mergeStateStatus": "BLOCKED",
              "reviewDecision": "REVIEW_REQUIRED", "statusCheckRollup": [], **fields}
        (self.root / f"{name}.json").write_text(json.dumps(pr))

    def session_prs(self, *numbers):
        sessions = self.root / ".claude/sessions"
        project = self.root / ".claude/projects/p"
        sessions.mkdir(parents=True)
        project.mkdir(parents=True)
        (sessions / "42.json").write_text('{"sessionId":"s"}')
        (project / "s.jsonl").write_text("".join(
            json.dumps({"type": "pr-link", "prUrl": f"https://x/pull/{n}"}, separators=(",", ":")) + "\n"
            for n in numbers))

    def status(self):
        result = subprocess.run(["/bin/bash", str(PR_STATUS), "b1"], env=self.env,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        return [" ".join(line.split("\t")[:2]) for line in result.stdout.splitlines()]

    def test_branch_pr_wins_over_session_prs(self):
        self.checkout_branch("feature")
        self.pr("branch", 1)
        self.pr("2", 2)
        self.session_prs(2)
        self.assertEqual(self.status(), ["👀 1"])

    def test_session_on_main_shows_its_open_prs_once(self):
        self.checkout_branch("main")
        self.pr("2", 2, state="MERGED")
        self.pr("3", 3)
        self.pr("4", 4, isDraft=True)
        self.session_prs(2, 3, 4, 3)
        self.assertEqual(self.status(), ["👀 3", "📝 4"])

    def test_branch_without_pr_shows_latest_finished_session_pr(self):
        self.checkout_branch("feature")
        self.pr("2", 2, state="CLOSED")
        self.pr("3", 3, state="MERGED")
        self.session_prs(2, 3)
        self.assertEqual(self.status(), ["🟣 3"])

    def test_check_in_progress_counts_as_running(self):
        self.checkout_branch("feature")
        self.pr("branch", 1, statusCheckRollup=[
            {"conclusion": "SUCCESS", "status": "COMPLETED"}, {"conclusion": "", "status": "IN_PROGRESS"}])
        self.assertEqual(self.status(), ["⏳ 1"])


class TabTidyPassTests(unittest.TestCase):
    """tidy.sh and snapshot.sh against a rex with one tab in `work` and an empty `old`."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="rcs-tab-pass-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        checkout = self.root / "checkout"
        subprocess.run(["git", "init", "-q", "-b", "feature", str(checkout)], check=True)
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        files = {
            "sessions.json": {"sessions": [{"session_id": "s1"}, {"session_id": "s2"}]},
            "s1.json": {"session_id": "s1", "label": "work", "windows": [
                {"window_id": "w1", "label": "ci: speedup", "layers": [{"blocks": [
                    {"block_id": "b1", "flavor": "com.superlogical.terminal.shell"}]}]}]},
            "s2.json": {"session_id": "s2", "label": "old", "windows": []},
            "process.json": {"foreground": {"cwd": str(checkout), "argv0": "claude"}},
            "title.json": {"title": "topic"},
            "program_status.json": {"records": [
                {"state": "done", "msg": "ship it?"}, {"id": "t", "state": "working", "msg": "a task"}]},
        }
        for name, content in files.items():
            (self.root / name).write_text(json.dumps(content))
        (self.root / "screen").write_text("hello\n\n❯ \n────\nlast line\n")
        stubs = {
            "rex": f"""case "$1 $2" in
  "ls --json") cat {self.root}/sessions.json ;;
  "session inspect") cat {self.root}/$3.json ;;
  "window ls") cat {self.root}/$4.json ;;
  "block call") cat {self.root}/$5.json ;;
  "block capture") cat {self.root}/screen ;;
  *) printf '%s\\n' "$*" >> {self.root}/calls ;;
esac""",
            "claude": f'printf "%s\\n" "$@" > {self.root}/args; cat > {self.root}/prompt; echo done',
            "gh": "exit 1",
        }
        for name, body in stubs.items():
            (bin_dir / name).write_text("#!/bin/bash\n" + body + "\n")
            (bin_dir / name).chmod(0o755)
        self.env = dict(os.environ, HOME=str(self.root), PATH=f"{bin_dir}:{os.environ['PATH']}")
        self.env.pop("XDG_STATE_HOME", None)

    def tidy(self, *args, **env):
        return subprocess.run(["/bin/bash", str(TIDY), *args], env=dict(self.env, **env),
                              capture_output=True, text=True, timeout=30)

    def allowed(self):
        args = (self.root / "args").read_text().splitlines()
        return args[args.index("--allowedTools") + 1:args.index("--max-turns")]

    def test_pass_gives_the_model_the_snapshot_and_only_tab_commands(self):
        result = self.tidy(TAB_TIDY_PINNED="w1,w9")
        self.assertEqual((result.returncode, result.stdout), (0, "done\n"), result.stderr)
        new_session = str(TIDY.parent / "new-session.sh")
        self.assertEqual(self.allowed(), [
            "Bash(rex ls:*)", "Bash(rex window ls:*)", "Bash(rex block capture:*)",
            "Bash(rex window rename:*)", "Bash(rex window move:*)",
            "Bash(rex session rename:*)", f"Bash({new_session}:*)"])
        prompt = (self.root / "prompt").read_text()
        self.assertIn(f"`{new_session} 'name' WINDOW_ID`", prompt)
        self.assertIn("## Pinned\n- w1\n- w9\n", prompt)
        self.assertIn("## Session work\nsession_id: s1\n\n### Tab 1\nwindow_id: w1\nlabel: ci: speedup\n"
                      "- pane b1\n  cwd: ~/checkout\n  program: claude\n  title: topic\n"
                      "  status: done, ship it?\n  repo: checkout\n  branch: feature\n", prompt)
        self.assertIn("    | hello\n    | last line\n", prompt)
        self.assertIn("## Ledger\nnone\n", prompt)
        # The session with no tabs left is removed.
        self.assertEqual((self.root / "calls").read_text().splitlines(), ["kill s2"])

    def test_session_closing_during_the_pass_does_not_stop_it(self):
        (self.root / "sessions.json").write_text(json.dumps(
            {"sessions": [{"session_id": "gone"}, {"session_id": "s1"}, {"session_id": "s2"}]}))
        result = self.tidy()
        self.assertEqual((result.returncode, result.stdout), (0, "done\n"), result.stderr)
        self.assertIn("## Session work\n", (self.root / "prompt").read_text())
        self.assertEqual((self.root / "calls").read_text().splitlines(), ["kill s2"])

    def test_pass_gets_the_outcomes_and_panes_of_the_orchestrators_ledger(self):
        ledger = self.root / ".local/state/rcs/orchestrator/ledger.md"
        ledger.parent.mkdir(parents=True)
        ledger.write_text("Orchestrator: b9\n\n## Needs you\n1. Ship it?\n\n## Outcomes\n### Faster CI\n"
                          "- Goal: under 5 minutes\n- Tabs: b1\n- Now: profiling\n")
        result = self.tidy()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("## Ledger\nOrchestrator: b9\n### Faster CI\n- Goal: under 5 minutes\n- Tabs: b1\n\n",
                      (self.root / "prompt").read_text())

    def test_dry_run_cannot_change_anything(self):
        result = self.tidy("--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.allowed(),
                         ["Bash(rex ls:*)", "Bash(rex window ls:*)", "Bash(rex block capture:*)"])
        self.assertIn("DRY RUN", (self.root / "prompt").read_text())
        self.assertFalse((self.root / "calls").exists())

    def test_skips_while_another_pass_runs(self):
        (self.root / ".local/state/rcs/tab-tidy/lock").mkdir(parents=True)
        result = self.tidy()
        self.assertEqual(result.returncode, 0)
        self.assertIn("already running", result.stderr)
        self.assertFalse((self.root / "args").exists())


@unittest.skipUnless(
    shutil.which("rex") and subprocess.run(
        ["rex", "--autostart=false", "whoami"], capture_output=True).returncode == 0,
    "needs a running Rex server")
class TabTidyDaemonTests(unittest.TestCase):
    def test_triggers_and_pins(self):
        with tempfile.TemporaryDirectory(prefix="rcs-tab-tidy-") as state:
            (Path(state) / "rcs/tab-tidy").mkdir(parents=True)
            result = subprocess.run(
                ["rex", "--autostart=false", "do", str(REPO / "tests/tab_tidy_daemon.lua"),
                 f"script={REPO / 'rex/tab-tidy/tab-tidy.lua'}"],
                env=dict(os.environ, XDG_STATE_HOME=state),
                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
