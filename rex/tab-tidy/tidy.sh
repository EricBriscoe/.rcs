#!/usr/bin/env bash
# Run one tidy pass over a Rex session: snapshot its tabs, then let Haiku
# (headless Claude Code) rename and reorder them with a small allowlist of
# `rex window` commands, then refresh the labels' PR status emoji.
#
# Usage: tidy.sh SESSION [--dry-run]
# Env:   TAB_TIDY_PINNED  comma-separated window IDs the person named themselves
#        TAB_TIDY_MODEL   model alias (default: haiku)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
session="${1:?usage: tidy.sh SESSION [--dry-run]}"
dry_run="${2:-}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/rcs/tab-tidy"
mkdir -p "$state"

# One pass per session at a time, whether started by the daemon or by hand.
lock="$state/lock-${session//[^A-Za-z0-9_-]/_}"
if ! mkdir "$lock" 2>/dev/null; then
  if [[ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]]; then
    rmdir "$lock" && mkdir "$lock"   # stale lock from a killed run
  else
    echo "tab-tidy: a pass is already running for $session" >&2
    exit 0
  fi
fi
trap 'rmdir "$lock" 2>/dev/null || true' EXIT

snapshot="$("$here/snapshot.sh" "$session")"
if [[ -z "$snapshot" ]]; then
  exit 0
fi

pinned="none"
if [[ -n "${TAB_TIDY_PINNED:-}" ]]; then
  pinned="$(tr ',' '\n' <<<"$TAB_TIDY_PINNED" | sed '/^$/d; s/^/- /')"
fi

allowed=("Bash(rex window ls:*)" "Bash(rex block capture:*)")
mode_note=""
if [[ "$dry_run" == "--dry-run" ]]; then
  mode_note=$'\n\nDRY RUN: do not rename or move anything. Reply with the changes you would make.'
else
  allowed+=("Bash(rex window rename:*)" "Bash(rex window move:*)")
fi

prompt="$(cat "$here/prompt.md")${mode_note}

## Pinned
${pinned}

## Snapshot
${snapshot}"

# Run from the state directory so no project CLAUDE.md loads. --setting-sources ""
# skips user settings (their hooks, plugins and permission mode); dontAsk denies
# every tool call outside the allowlist instead of prompting.
cd "$state"
REX_SESSION="$session" REX_BLOCK="" command claude -p \
  --model "${TAB_TIDY_MODEL:-haiku}" \
  --setting-sources "" \
  --strict-mcp-config \
  --disable-slash-commands \
  --no-session-persistence \
  --tools Bash \
  --permission-mode dontAsk \
  --allowedTools "${allowed[@]}" \
  --max-turns 30 \
  <<<"$prompt"

# The agent writes labels without PR status emoji; put them back.
[[ "$dry_run" == "--dry-run" ]] || "$here/badges.sh" "$session"
