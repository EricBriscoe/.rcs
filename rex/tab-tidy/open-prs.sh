#!/usr/bin/env bash
# Open the pull requests of every pane in the tab holding BLOCK (see
# pr-status.sh) in the browser of the Rex app CLIENT. Bound to a key by a
# rex.action in init.lua.
# Usage: open-prs.sh BLOCK [CLIENT]
set -euo pipefail
# Rex actions run with a bare PATH.
export PATH="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS:/opt/homebrew/bin:/usr/local/bin:$PATH"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
block="$1"

window="$(rex block inspect "$block" --json | jq -r '.block.window_id')"
urls="$(rex window ls -s "$block" --json | jq -r --arg w "$window" '
  .windows[] | select(.window_id == $w) | .layers[].blocks[]
  | select(.flavor == "com.superlogical.terminal.shell") | .block_id
' | while read -r pane; do
  dir="$(rex block call -b "$pane" process </dev/null | jq -r '.foreground.cwd // .ancestors[0].cwd // empty')"
  "$here/pr-status.sh" "$dir" | cut -f4
done | awk '!seen[$0]++')"

[[ -n "$urls" ]] || { echo "no pull requests for this tab's branches" >&2; exit 1; }
# shellcheck disable=SC2086  # one URL per line
rex ${2:+-C "$2"} open $urls
