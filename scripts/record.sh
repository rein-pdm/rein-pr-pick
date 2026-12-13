#!/usr/bin/env bash
# Usage: record.sh <url> <outcome>
# Record the pull request or issue as handled today, so the next pick skips it.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
[ $# -eq 2 ] || { echo "usage: record.sh <url> <outcome>" >&2; exit 2; }
tmp="$(mktemp)"
jq --arg k "$1" --arg v "$2" '.[$k] = $v' "$STATE" >"$tmp"
mv "$tmp" "$STATE"
tmp="$(mktemp)"
jq --arg k "$1" --arg t "$(date -u +%FT%TZ)" '.[$k] = $t' "$AT" >"$tmp"
mv "$tmp" "$AT"
printf '%s\n' "$DAY" >"$RUN"
