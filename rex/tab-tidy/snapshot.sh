#!/usr/bin/env bash
# Print a plain-text snapshot of one Rex session for the tidy agent: the
# session's name and ID, then each tab's position, ID and label, and for each pane its working directory,
# foreground program, terminal title, what its agent last reported, repository,
# branch and pull requests, and the last screen lines.
# Usage: snapshot.sh SESSION [LINES]
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
session="$1" lines="${2:-120}"

rex session inspect "$session" --json | jq -r '"## Session \(.label)\nsession_id: \(.session_id)\n"'

rex window ls -s "$session" --json | jq -r '
  .windows | to_entries[] |
  "\(.key + 1)\t\(.value.window_id)\t\(.value.label)\t\([.value.layers[].blocks[] | select(.flavor == "com.superlogical.terminal.shell") | .block_id] | join(","))"
' | while IFS=$'\t' read -r position window label blocks; do
  printf '### Tab %s\nwindow_id: %s\nlabel: %s\n' "$position" "$window" "$label"
  IFS=',' read -ra block_ids <<<"$blocks"
  for block in "${block_ids[@]}"; do
    [[ -n "$block" ]] || continue
    process="$(rex block call -b "$block" process -s "$block" 2>/dev/null || echo '{}')"
    title="$(rex block call -b "$block" title -s "$block" 2>/dev/null | jq -r '.title // ""' || true)"
    cwd="$(jq -r '.foreground.cwd // .ancestors[0].cwd // "?"' <<<"$process")"
    printf -- '- pane %s\n  cwd: %s\n  program: %s\n  title: %s\n' \
      "$block" "$(sed "s|^$HOME|~|" <<<"$cwd")" \
      "$(jq -r '.foreground.argv0 // .foreground.name // "?"' <<<"$process")" "$title"
    rex block call -b "$block" program_status -s "$block" 2>/dev/null \
      | jq -r '.records[]? | select(.id == null and .msg != null) | "  status: \(.state), \(.msg)"' || true
    # Repository (named after the main checkout, so worktrees share it) and branch.
    if common="$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
      printf '  repo: %s\n  branch: %s\n' "$(basename "$(dirname "$common")")" \
        "$(git -C "$cwd" branch --show-current)"
    fi
    "$here/pr-status.sh" "$block" | while IFS=$'\t' read -r _ number status _ pr_title; do
      printf '  pr: #%s (%s) %s\n' "$number" "$status" "$pr_title"
    done
    printf '  screen (last %s non-empty lines):\n' "$lines"
    # Drop blank lines and Claude Code's input box and status chrome so the tail
    # shows the conversation rather than the prompt frame.
    rex block capture -b "$block" -s "$block" 2>/dev/null \
      | grep -Ev '^[[:space:]]*$|^[[:space:]]*[─━]+[[:space:]]*$|^❯[[:space:]]*$|⏵⏵|^[[:space:]]*⎿  Tip:|\[-\][[:space:]]*$' \
      | tail -n "$lines" \
      | cut -c1-160 | sed 's/^/    | /' || true
  done
  printf '\n'
done
