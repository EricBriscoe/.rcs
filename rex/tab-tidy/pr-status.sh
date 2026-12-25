#!/usr/bin/env bash
# Print the GitHub pull requests of a Rex terminal, one tab-separated line each:
# emoji, number, status words, URL, title. That is the PR of the branch checked
# out in its folder. Without one (a Claude session often sits in the main
# checkout while it works in a worktree), it is the PRs its Claude session worked
# on: the open ones, or else the latest.
# Usage: pr-status.sh BLOCK
set -uo pipefail

# How close the PR is to merging; first match wins.
pr_line() {
  GH_PROMPT_DISABLED=1 gh pr view "$@" \
  --json number,title,url,state,isDraft,mergeable,mergeStateStatus,reviewDecision,statusCheckRollup \
  --jq '
  # A check that is still running has an empty conclusion.
  [.statusCheckRollup[] | (.conclusion | select(. != "")) // .state] as $checks
  | (if .state == "MERGED" then "🟣 merged"
    elif .state == "CLOSED" then "⚫ closed"
    elif .isDraft then "📝 draft"
    elif .mergeable == "CONFLICTING" then "⚠️ conflicts"
    elif any($checks[]; IN("FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE")) then "❌ checks failing"
    elif any($checks[]; . == null or IN("PENDING", "EXPECTED")) then "⏳ checks running"
    elif .reviewDecision == "CHANGES_REQUESTED" then "🔁 changes requested"
    elif IN(.mergeStateStatus; "CLEAN", "HAS_HOOKS", "UNSTABLE") then "✅ ready to merge"
    elif .mergeStateStatus == "BEHIND" then "⬇️ behind base"
    elif .mergeStateStatus == "UNKNOWN" then "❔ status pending"
    else "👀 needs review" end) as $s
  | [($s | split(" ")[0]), .number, ($s | split(" ")[1:] | join(" ")), .url, .title] | @tsv
  ' 2>/dev/null </dev/null
}

process="$(rex block call -b "$1" process -s "$1" </dev/null 2>/dev/null)" || exit 0
dir="$(jq -r '.foreground.cwd // .ancestors[0].cwd // empty' <<<"$process")"
if [[ -n "$dir" ]] && cd "$dir" 2>/dev/null; then
  case "$(git branch --show-current 2>/dev/null)" in
    ""|main|master) ;;
    *) pr_line && exit 0 ;;
  esac
fi

# Claude Code maps its process to a session, and records in the session's
# transcript each PR it worked on.
pid="$(jq -r '.foreground.pid // empty' <<<"$process")"
session="$(jq -r '.sessionId // empty' "$HOME/.claude/sessions/$pid.json" 2>/dev/null)"
[[ -n "$session" ]] || exit 0
open="" closed=""
while read -r url; do
  line="$(pr_line "$url")" || continue
  case "$line" in
    🟣*|⚫*) closed="$line" ;;
    *) open=1; printf '%s\n' "$line" ;;
  esac
done < <(grep -h '"type":"pr-link"' "$HOME"/.claude/projects/*/"$session.jsonl" 2>/dev/null \
  | jq -r 'select(.type == "pr-link").prUrl' | awk '!seen[$0]++')
[[ -n "$open" || -z "$closed" ]] || printf '%s\n' "$closed"
