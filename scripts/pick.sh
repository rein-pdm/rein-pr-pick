#!/bin/sh
# Usage: pick.sh <input-file>
# The input file has two lines: the run id (empty when none), then the targets.
# It is removed after it is read, so no value is ever parsed as shell code.
# Write the pick file for the targets, then print it. Exits 1 when a step
# fails and 2 on a usage error. Each error line names the step and ends with a
# run code.
run_code="pick-$(date +%s)-$$"
problem() { echo "pick.sh: $1 (run code $run_code)" >&2; }

input=${1:-}
[ -f "$input" ] || { problem "usage: pick.sh <input-file>"; exit 2; }
run=$(sed -n 1p "$input")
targets=$(sed -n 2p "$input")
rm -f "$input"
# A placeholder run id is no run id: it must never reach --run.
case "$run" in ''|-|[Nn]one|NONE|null|[Nn]/[Aa]) run= ;; esac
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

# A fresh pick file may belong to another run. It is overwritten, and the warning says so.
[ -s "$pick" ] && [ -n "$(find "$pick" -mmin -360)" ] &&
  echo "pick.sh: warning: overwriting fresh pick file $pick (run code $run_code)" >&2
pr-pick-rs "$@" > "$pick" || { problem "pr-pick-rs failed for targets $*"; exit 1; }
[ -s "$pick" ] || { problem "pick file $pick is empty"; exit 1; }
cat "$pick"
