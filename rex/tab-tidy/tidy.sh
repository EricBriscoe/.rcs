#!/usr/bin/env bash
# Run one tidy pass over every Rex session: snapshot all tabs, then let Haiku
# (headless Claude Code) move tabs between sessions, name the sessions, and
# rename and reorder the tabs with a small allowlist of `rex` commands. Then
# remove sessions the pass emptied and refresh the labels' PR status emoji.
#
# Usage: tidy.sh [--dry-run]
# Env:   TAB_TIDY_PINNED  comma-separated window IDs the person named themselves
#        TAB_TIDY_MODEL   model alias (default: haiku)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dry_run="${1:-}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/rcs/tab-tidy"
mkdir -p "$state"

# One pass at a time, whether started by the daemon or by hand.
lock="$state/lock"
if ! mkdir "$lock" 2>/dev/null; then
  if [[ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]]; then
    rmdir "$lock" && mkdir "$lock"   # stale lock from a killed run
  else
    echo "tab-tidy: a pass is already running" >&2
    exit 0
  fi
fi
trap 'rmdir "$lock" 2>/dev/null || true' EXIT

sessions() { rex ls --json </dev/null | jq -r '.sessions[].session_id'; }

# A session can close while the pass runs; that must not stop the others.
snapshot="$(sessions | while read -r session; do "$here/snapshot.sh" "$session" </dev/null || true; done)"
if [[ -z "$snapshot" ]]; then
  exit 0
fi

pinned="none"
if [[ -n "${TAB_TIDY_PINNED:-}" ]]; then
  pinned="$(tr ',' '\n' <<<"$TAB_TIDY_PINNED" | sed '/^$/d; s/^/- /')"
fi

allowed=("Bash(rex ls:*)" "Bash(rex window ls:*)" "Bash(rex block capture:*)")
mode_note=""
if [[ "$dry_run" == "--dry-run" ]]; then
  mode_note=$'\n\nDRY RUN: do not move, create or rename anything. Reply with the changes you would make.'
else
  allowed+=("Bash(rex window rename:*)" "Bash(rex window move:*)"
    "Bash(rex session rename:*)" "Bash($here/new-session.sh:*)")
fi

ledger="$("$here/ledger.sh")"
instructions="$(cat "$here/prompt.md")"
prompt="${instructions//NEW_SESSION/$here/new-session.sh}${mode_note}

## Pinned
${pinned}

## Ledger
${ledger:-none}

## Snapshot
${snapshot}"

# Run from the state directory so no project CLAUDE.md loads. --setting-sources ""
# skips user settings (their hooks, plugins and permission mode); dontAsk denies
# every tool call outside the allowlist instead of prompting.
cd "$state"
env -u REX_SESSION REX_BLOCK="" claude -p \
  --model "${TAB_TIDY_MODEL:-haiku}" \
  --setting-sources "" \
  --strict-mcp-config \
  --disable-slash-commands \
  --no-session-persistence \
  --tools Bash \
  --permission-mode dontAsk \
  --allowedTools "${allowed[@]}" \
  --max-turns 80 \
  <<<"$prompt"

[[ "$dry_run" == "--dry-run" ]] && exit 0

# A session whose tabs all moved away stays behind empty; remove it. Then put
# back the PR status emoji, which the agent leaves off the labels it writes.
sessions | while read -r session; do
  if [[ "$(rex window ls -s "$session" --json </dev/null | jq '.windows | length')" == 0 ]]; then
    rex kill "$session" </dev/null >/dev/null
  else
    "$here/badges.sh" "$session" </dev/null || true
  fi
done
