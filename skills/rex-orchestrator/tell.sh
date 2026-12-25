#!/usr/bin/env bash
# Type the message on stdin into the agent in a tab, press Enter, and show the
# tab's screen so you can see that it arrived.
# Usage: tell.sh BLOCK <<'MSG'
set -euo pipefail
rex send -s "$1" -b "$1" "$(cat)"
rex send-key -s "$1" -b "$1" enter
sleep 1
rex capture -s "$1" -b "$1" --trim | grep -v '^[[:space:]]*$' | tail -n 12
