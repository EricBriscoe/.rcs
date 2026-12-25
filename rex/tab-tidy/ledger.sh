#!/usr/bin/env bash
# Print the parts of the rex-orchestrator skill's ledger that matter for
# organizing tabs: the orchestrator's pane, and each outcome with its goal and
# panes. Prints nothing when there is no ledger.
set -euo pipefail
ledger="${XDG_STATE_HOME:-$HOME/.local/state}/rcs/orchestrator/ledger.md"
[[ -f "$ledger" ]] || exit 0
grep -E '^(Orchestrator:|### |- (Goal|Tabs):)' "$ledger" || true
