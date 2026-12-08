# Rex tab tidy

Keeps every Rex session's tabs named `project: task` and grouped by project,
because tabs open, close and change jobs faster than anyone renames them.

## How it works

- `tab-tidy.lua` runs under `rex do --all`, kept alive by a LaunchAgent
  (`com.eric.rex-tab-tidy`). It never starts a Rex server itself.
- **Triggers.** A tab opening or closing, or a terminal changing folder,
  starts a pass after 45s of quiet. Foreground program and title changes
  only mark the session as changed. Every 10 minutes, a timer tidies
  sessions that changed since their last pass. One session
  gets at most one pass every 3 minutes.
- **A pass** (`tidy.sh SESSION`) takes a text snapshot of the session with
  `snapshot.sh`: each tab's label, and each pane's folder, program, title and
  last screen lines. It then runs headless Claude Code on Haiku with
  `prompt.md`. Haiku applies its own changes, but the only commands it can run
  are `rex window ls|rename|move` and `rex block capture`. Every other tool
  call is denied (`--permission-mode dontAsk`). User settings, hooks, plugins
  and MCP servers are skipped (`--setting-sources ""`, `--strict-mcp-config`).
- **PR status.** Each pane in a GitHub checkout on a branch other than
  `main`/`master` contributes that branch's pull request (`pr-status.sh`, via
  `gh`). The snapshot lists it so Haiku can name the tab after the PR, and
  `badges.sh` starts the label with one emoji per PR: ✅ ready to merge,
  👀 needs review, ⏳ checks running, ❌ checks failing, 🔁 changes requested,
  ⚠️ conflicts, ⬇️ behind base, 📝 draft, ❔ not computed yet, 🟣 merged,
  ⚫ closed. `badges.sh` uses no model; it runs after every pass and every
  5 minutes, since PRs change on GitHub without anything happening in Rex.
- **Re-sorting.** Each pass re-sorts the whole session. Groups keep the order
  of their first tab, so tabs only move when a group is split.
- **Your names win.** A tab you rename yourself is pinned (in
  `~/.local/state/rcs/tab-tidy/pins.json`). It's skipped until its folder
  changes or a different program starts in it. Pinned tabs are still sorted.

## Use

```sh
./install.sh                     # install or refresh the LaunchAgent (setup.sh does this)
./install.sh --uninstall         # stop and remove it
./tidy.sh "$REX_BLOCK" --dry-run # show what a pass would change in this session
./tidy.sh "$REX_BLOCK"           # tidy this session now
./badges.sh "$REX_BLOCK"         # refresh this session's PR emoji now
tail -f ~/.local/state/rcs/tab-tidy/daemon.log
```

To try timing changes without reinstalling, stop the agent and run
`rex do tab-tidy.lua --all dir="$PWD" quiet=5 min_gap=0 tick=60 pr_tick=60`.

## Cost

A pass is one short Haiku session (about 5–15s, typically 2–6 tool calls)
billed to your Claude plan. Passes only happen after changes, so an idle Mac
costs nothing.

## Notes

- `rex.exec` must not be wrapped in `pcall`. Inside `pcall` it returns before
  the command finishes, and the pass's renames get pinned as if you'd made
  them.
- Window-label events carry no client ID. The pass's own renames are told
  apart by timing (they arrive while the pass runs) and by matching the
  labels read after the pass.
