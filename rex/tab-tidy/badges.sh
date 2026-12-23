#!/usr/bin/env bash
# Start each tab label in a Rex session with one status emoji per pull request
# its panes work on (see pr-status.sh), replacing any earlier ones. They follow
# the emoji tab-tidy.lua puts first for what the tab's agent is doing.
# Usage: badges.sh SESSION
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
session="$1"
states=(✋ 💥 🏁 🏃 💤)
badge_re='^(🟣|⚫|📝|⚠️|❌|⏳|🔁|✅|⬇️|❔|👀)+ '

rex window ls -s "$session" --json | jq -r '
  .windows[] |
  "\(.window_id)\t\(.label)\t\([.layers[].blocks[] | select(.flavor == "com.superlogical.terminal.shell") | .block_id] | join(","))"
' | while IFS=$'\t' read -r window label blocks; do
  badges="" seen=" "
  IFS=',' read -ra block_ids <<<"$blocks"
  for block in "${block_ids[@]}"; do
    while IFS=$'\t' read -r emoji _ _ url _; do
      [[ -n "$url" && "$seen" != *" $url "* ]] || continue
      seen+="$url " badges+="$emoji"
    done < <("$here/pr-status.sh" "$block")
  done
  state=""
  for emoji in "${states[@]}"; do
    [[ "$label" == "$emoji"* ]] && state="$emoji"
  done
  rest="${label#"$state"}"
  name="$(perl -pe "s/$badge_re//" <<<"${rest# }")"
  prefix="$state$badges"
  new="${prefix:+$prefix }$name"
  [[ "$new" == "$label" ]] || rex window rename -s "$session" "$window" "$new" </dev/null >/dev/null
done
