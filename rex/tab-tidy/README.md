# Rex tab tidy

Keeps Rex organized: tabs sorted into one session per workstream, sessions
named after their work, and tabs named `category: task`, because tabs open,
close and change jobs faster than anyone reorganizes them.

## How it works

- `tab-tidy.lua` runs under `rex do --all`, kept alive by a LaunchAgent
  (`com.eric.rex-tab-tidy`). It never starts a Rex server itself.
- **Triggers.** A session or tab opening, a tab closing, a shell changing
  folder, or a terminal title changing starts a pass after 45s of quiet. An
  agent's title is the topic of its conversation, so tabs are renamed soon
  after their work changes. Other foreground program changes only mark that
  something changed. Every 10 minutes, a timer runs a pass if
  anything changed since the last one. Passes are at least 3 minutes apart.
- **A pass** (`tidy.sh`) covers every session at once. It takes a text
  snapshot with `snapshot.sh`: each session's name, each tab's label, and
  each pane's folder, program, title, agent status and last screen lines. It then runs
  headless Claude Code on Haiku with `prompt.md`. Haiku applies its own
  changes, but the only commands it can run are `rex ls`,
  `rex window ls|rename|move`, `rex session rename`, `rex block capture` and
  `new-session.sh`. Every other tool call is denied
  (`--permission-mode dontAsk`). User settings, hooks, plugins and MCP
  servers are skipped (`--setting-sources ""`, `--strict-mcp-config`).
- **Sessions.** Haiku judges the organization as a whole: it moves tabs that
  serve the same goal into one session, splits a session that mixes
  unrelated work (`new-session.sh` creates a session from a tab), and names
  each session after its work. It keeps a tab where it is while it fits, and
  keeps a session name you chose while it still describes the tabs. `tidy.sh`
  removes a session once all its tabs have moved away.
- **Orchestrator.** The [rex-orchestrator](../../skills/rex-orchestrator/SKILL.md)
  skill keeps a ledger of what you want done and which panes work on it
  (`~/.local/state/rcs/orchestrator/ledger.md`). `ledger.sh` adds its outcomes
  to the prompt, so a session's tabs follow one goal, tabs carry the
  words the orchestrator uses with you, and its own tab gets a session. The
  daemon checks the ledger every 30s, and a changed outcome or pane starts a
  pass the same way a new title does.
- **Categories.** Within a session, the label's category tells the tabs
  apart: a ticket, record type or kind of work.
- **PR status.** Each pane contributes the pull request of its checked-out
  branch or, when that has none (a session on `main` that works in a worktree,
  a detached HEAD, a new branch), the open PRs its Claude session worked on, or
  else the latest one (`pr-status.sh`, via `gh` and Claude Code's transcripts).
  The snapshot lists them so Haiku can name the tab after the PR, and
  `badges.sh` starts the label with one emoji per PR: ✅ ready to merge,
  👀 needs review, ⏳ checks running, ❌ checks failing, 🔁 changes requested,
  ⚠️ conflicts, ⬇️ behind base, 📝 draft, ❔ not computed yet, 🟣 merged,
  ⚫ closed. `badges.sh` uses no model; it runs after every pass and every
  5 minutes, since PRs change on GitHub without anything happening in Rex.
- **Agent state.** Each label starts with what the tab's agent reports it is
  doing (Rex's program status, which Claude Code sets): 🏃 working, ✋ blocked
  on you, 🏁 finished and not yet looked at, 💤 idle, 💥 failed. A tab with
  several panes shows the most urgent. `tab-tidy.lua` updates it within a
  second or two of a change, with no model. A plain shell has none.
- **Re-sorting.** Each pass re-sorts every session. Groups keep the order
  of their first tab, so tabs only move when a group is split.
- **Your names win.** A tab you rename yourself is pinned (in
  `~/.local/state/rcs/tab-tidy/pins.json`). It's skipped until its folder
  changes or a different program starts in it. Pinned tabs are still sorted.
  If a pass renames one anyway, `tab-tidy.lua` puts your name back.

## Use

```sh
./install.sh                     # install or restart the LaunchAgent (setup.sh does this);
                                 # run it after pulling, to load the new tab-tidy.lua
./install.sh --uninstall         # stop and remove it
./tidy.sh --dry-run              # show what a pass would change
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
- A shell's folder comes from `terminal.process_changed`, which carries the
  foreground program's folder. `terminal.pwd_changed` only fires for shells
  that report their folder to the terminal, and the shells here don't.
- A session's first tab is created before a script can hear that session's
  events, so `session_created` is what starts a pass for a new session.
- Agents must not name sessions after their own task, or they undo the names
  a pass chose. `rex skill setup --session-naming=false` turns that off in
  the Rex SessionStart hook, and later runs of `rex skill setup` keep it.
- Window-label events carry no client ID. The pass's own renames are told
  apart by timing (they arrive while the pass runs) and by matching the
  labels read after the pass.
