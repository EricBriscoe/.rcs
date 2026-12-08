#!/usr/bin/env bash
# Print a plain-text snapshot of one Rex session's tabs for the tidy agent:
# each tab's position, ID and label, and for each pane its working directory,
# foreground program, terminal title and the last screen lines.
# Usage: snapshot.sh SESSION [LINES]
set -euo pipefail
session="$1" lines="${2:-40}"

rex window ls -s "$session" --json | jq -r '
  .windows | to_entries[] |
  "\(.key + 1)\t\(.value.window_id)\t\(.value.label)\t\([.value.layers[].blocks[] | select(.flavor == "com.superlogical.terminal.shell") | .block_id] | join(","))"
' | while IFS=$'\t' read -r position window label blocks; do
  printf '### Tab %s\nwindow_id: %s\nlabel: %s\n' "$position" "$window" "$label"
  IFS=',' read -ra block_ids <<<"$blocks"
  for block in "${block_ids[@]}"; do
    [[ -n "$block" ]] || continue
    process="$(rex block call -b "$block" process 2>/dev/null || echo '{}')"
    title="$(rex block call -b "$block" title 2>/dev/null | jq -r '.title // ""' || true)"
    printf -- '- pane %s\n  cwd: %s\n  program: %s\n  title: %s\n  screen (last %s non-empty lines):\n' \
      "$block" \
      "$(jq -r '.foreground.cwd // .ancestors[0].cwd // "?"' <<<"$process" | sed "s|^$HOME|~|")" \
      "$(jq -r '.foreground.argv0 // .foreground.name // "?"' <<<"$process")" \
      "$title" "$lines"
    # Drop blank lines and Claude Code's input box and status chrome so the tail
    # shows the conversation rather than the prompt frame.
    rex block capture -b "$block" 2>/dev/null \
      | grep -Ev '^[[:space:]]*$|^[[:space:]]*[─━]+[[:space:]]*$|^❯[[:space:]]*$|⏵⏵|^[[:space:]]*⎿  Tip:|\[-\][[:space:]]*$' \
      | tail -n "$lines" \
      | cut -c1-160 | sed 's/^/    | /' || true
  done
  printf '\n'
done
