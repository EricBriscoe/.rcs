#!/usr/bin/env bash
# Start each tab label in a Rex session with one status emoji per pull request
# its panes have checked out (see pr-status.sh), replacing any earlier ones.
# Usage: badges.sh SESSION
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
session="$1"
badge_re='^(🟣|⚫|📝|⚠️|❌|⏳|🔁|✅|⬇️|❔|👀)+ '

rex window ls -s "$session" --json | jq -r '
  .windows[] |
  "\(.window_id)\t\(.label)\t\([.layers[].blocks[] | select(.flavor == "com.superlogical.terminal.shell") | .block_id] | join(","))"
' | while IFS=$'\t' read -r window label blocks; do
  badges="" seen=" "
  IFS=',' read -ra block_ids <<<"$blocks"
  for block in "${block_ids[@]}"; do
    dir="$(rex block call -b "$block" process </dev/null 2>/dev/null | jq -r '.foreground.cwd // .ancestors[0].cwd // empty')" || continue
    while IFS=$'\t' read -r emoji _ _ url _; do
      [[ -n "$url" && "$seen" != *" $url "* ]] || continue
      seen+="$url " badges+="$emoji"
    done < <("$here/pr-status.sh" "$dir")
  done
  name="$(perl -pe "s/$badge_re//" <<<"$label")"
  new="${badges:+$badges }$name"
  [[ "$new" == "$label" ]] || rex window rename -s "$session" "$window" "$new" </dev/null >/dev/null
done
