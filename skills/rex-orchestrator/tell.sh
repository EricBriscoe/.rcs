#!/usr/bin/env bash
# Type the message on stdin into the agent in a tab, press Enter, and show the
# tab's screen so you can see that it arrived. A draft the user left in Claude
# Code's input box is stashed first and comes back once the message is sent. An
# open menu would take the text as key presses, so then nothing is sent.
# Usage: tell.sh BLOCK <<'MSG'
set -euo pipefail
# The last prompt mark: indented in a menu, at the margin in the input box. Text
# that Claude Code dims is its own suggestion, not a draft.
prompt=$(rex capture -s "$1" -b "$1" --trim --format vt | grep '❯' | tail -n 1 |
  perl -CS -pe 's/\e\[2m.*?(\e\[0m|$)//g; s/\e\[\d*C/ /g; s/\e\[[\d;]*m//g; s/\x{a0}/ /g' || true)
case $prompt in
  ' '*) echo "tell.sh: a menu is open, nothing was sent" >&2; exit 1 ;;
  ❯*[![:space:]]*) rex send-key -s "$1" -b "$1" ctrl+s ;;
esac
rex send -s "$1" -b "$1" "$(cat)"
rex send-key -s "$1" -b "$1" enter
sleep 1
rex capture -s "$1" -b "$1" --trim | grep -v '^[[:space:]]*$' | tail -n 12
