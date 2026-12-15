#!/usr/bin/env bash
# Create a Rex session named LABEL that holds only the tab WINDOW, moved from
# wherever it is, and print the new session's ID. The tidy agent uses this to
# split a session, since `rex session new` alone starts with an empty shell tab.
# Usage: new-session.sh LABEL WINDOW
set -euo pipefail
label="$1" window="$2"
created="$(rex session new "$label" --json </dev/null)"
session="$(jq -r '.session_id' <<<"$created")"
rex window move "$window" --to "$session" </dev/null >/dev/null
rex window close "$(jq -r '.initial_windows[0].window_id' <<<"$created")" </dev/null >/dev/null
echo "$session"
