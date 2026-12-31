#!/bin/sh
# Usage: pick.sh <input-file>
# The input file has two lines: the run id (empty when none), then the targets.
# It is removed after it is read, so no value is ever parsed as shell code.
# Write the pick file for the targets, then print it as one JSON object. When a
# fresh pick file is overwritten, the object gets a "warning" key too.
# Exits 1 when a step fails and 2 on a usage error. Each error line names the
# step and ends with a run code.
run_code="pick-$(date +%s)-$$"
problem() { echo "pick.sh: $1 (run code $run_code)" >&2; }
# redact: filters tokens, keys, cookies and URL credentials from stdin.
redact() {
  sed -E \
    -e 's#(https?://)[^/@ ]+@#\1[redacted]@#g' \
    -e 's/(gh[pousr]_|github_pat_)[A-Za-z0-9_]+/[redacted]/g' \
    -e 's/Bearer [^ ]+/Bearer [redacted]/g' \
    -e 's/([Tt]oken|[Pp]assword|[Ss]ecret|[Kk]ey|[Cc]ookie|[Aa]uthorization)([=: ]+)[^ ]+/\1\2[redacted]/g'
}

input=${1:-}
[ -f "$input" ] || { problem "usage: pick.sh <input-file>"; exit 2; }
run=$(sed -n 1p "$input")
targets=$(sed -n 2p "$input")
rm -f "$input"
# A placeholder run id is no run id: it must never reach --run.
case "$run" in ''|-|[Nn]one|NONE|null|NULL|Null|[Nn]il|undefined|[Nn]/[Aa]) run= ;; esac
set -f
# shellcheck disable=SC2086 # word splitting is the point: targets are space-separated
set -- $targets
[ $# -ge 1 ] || { problem "no targets in input file"; exit 2; }

if [ -n "$run" ]; then
  pick=$(mark-pr-as-locally-selected-for-work --run "$run" "$@") ||
    { problem "mark-pr-as-locally-selected-for-work failed for targets $*"; exit 1; }
else
  pick=$(mark-pr-as-locally-selected-for-work "$@") ||
    { problem "mark-pr-as-locally-selected-for-work failed for targets $*"; exit 1; }
fi

# A fresh pick file may belong to another run. It is overwritten, and the warning
# goes to stderr and into the JSON.
warning=
if [ -s "$pick" ] && [ -n "$(find "$pick" -mmin -360)" ]; then
  warning="overwriting fresh pick file $pick (run code $run_code)"
  echo "pick.sh: warning: $warning" >&2
fi
if ! err=$(pr-pick-rs "$@" 2>&1 >"$pick"); then
  cause=$(printf '%s\n' "$err" | grep . | tail -n 1 | cut -c1-120 | redact)
  problem "pr-pick-rs failed for targets $*${cause:+: $cause}"
  exit 1
fi
[ -s "$pick" ] || { problem "pick file $pick is empty"; exit 1; }
# jq checks that the pick is one JSON object and adds the warning when there is one.
jq -c --arg w "$warning" 'if $w == "" then . else . + {warning: $w} end' "$pick" ||
  { problem "pick file $pick is not one JSON object"; exit 1; }
