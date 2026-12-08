#!/usr/bin/env bash
# Print the GitHub pull request for the branch checked out in DIR, as one
# tab-separated line: emoji, number, status words, URL, title. Prints nothing
# when DIR isn't a GitHub checkout or its branch has no PR.
# Usage: pr-status.sh DIR
set -uo pipefail
cd "$1" 2>/dev/null || exit 0
case "$(git branch --show-current 2>/dev/null)" in ""|main|master) exit 0 ;; esac

# How close the PR is to merging; first match wins.
GH_PROMPT_DISABLED=1 gh pr view \
  --json number,title,url,state,isDraft,mergeable,mergeStateStatus,reviewDecision,statusCheckRollup \
  --jq '
  [.statusCheckRollup[] | .conclusion // .state] as $checks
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
  ' 2>/dev/null || true
