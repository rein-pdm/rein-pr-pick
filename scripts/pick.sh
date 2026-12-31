#!/bin/sh
# Usage: pick.sh <input-file>
# The input file has two lines: the run id (empty when none), then the targets.
# It is removed after it is read, so no value is ever parsed as shell code.
# Prints one JSON object with ok, pick, command, error_text and run_code. On
# success pick is the pick file's JSON, with a "warning" key when a fresh pick
# file was overwritten. Exits 0 on success, 1 when a step fails, 2 on usage.
. "$(dirname "$0")/problem.sh"
command="$0 ${1:-}"
# redact: filters tokens, keys, cookies and URL credentials from stdin.
redact() {
  sed -E \
    -e 's#(https?://)[^/@ ]+@#\1[redacted]@#g' \
    -e 's/(gh[pousr]_|github_pat_)[A-Za-z0-9_]+/[redacted]/g' \
    -e 's/Bearer [^ ]+/Bearer [redacted]/g' \
    -e 's/([A-Za-z_]*(TOKEN|PASSWORD|SECRET|KEY|COOKIE|AUTHORIZATION|Token|Password|Secret|Key|Cookie|Authorization|token|password|secret|key|cookie|authorization)"?[=: ]+"?)[^ ",}]+/\1[redacted]/g'
}
# fail <exit code> <message>: print the failure object and exit with the code.
# The pick is a placeholder that is not a "none" pick.
fail() {
  text=$(problem_line "$2")
  printf '%s\n' "$text" >&2
  jq -cn --arg p '{"pr":"-","pass":0,"retry":false,"none":false,"warning":"pick failed"}' \
    --arg c "$command" --arg e "$(printf '%s' "$text" | cut -c1-200)" --arg r "$run_code" \
    '{ok: false, pick: $p, command: $c, error_text: $e, run_code: $r}'
  exit "$1"
}

input=${1:-}
[ -f "$input" ] || fail 2 "usage: pick.sh <input-file>. Write the input file, then run it again."
run=$(sed -n 1p "$input")
targets=$(sed -n 2p "$input")
rm -f "$input"
# A placeholder run id is no run id: it must never reach --run.
case "$run" in ''|-|[Nn]one|NONE|null|NULL|Null|[Nn]il|undefined|[Nn]/[Aa]) run= ;; esac
set -f
# shellcheck disable=SC2086 # word splitting is the point: targets are space-separated
set -- $targets
[ $# -ge 1 ] || fail 2 "no targets in input file. Write the targets on line 2, then run it again."

if [ -n "$run" ]; then
  pick=$(mark-pr-as-locally-selected-for-work --run "$run" "$@") ||
    fail 1 "mark-pr-as-locally-selected-for-work failed for targets $*. Start again with the same targets."
else
  pick=$(mark-pr-as-locally-selected-for-work "$@") ||
    fail 1 "mark-pr-as-locally-selected-for-work failed for targets $*. Start again with the same targets."
fi
[ -n "$pick" ] ||
  fail 1 "mark-pr-as-locally-selected-for-work printed no pick file for targets $*. Start again with the same targets."

# A fresh pick file may belong to another run. It is replaced, and the warning
# goes to stderr and into the JSON.
warning=
if [ -s "$pick" ] && [ -n "$(find "$pick" -mmin -360)" ]; then
  warning="overwriting fresh pick file $pick (run code $run_code)"
  echo "pick.sh: warning: $warning" >&2
fi
# The new pick goes to a temp file next to the pick file. The move replaces the
# pick file only after the run succeeds, so a failed run keeps the old one.
new="$pick.$$.tmp"
if ! err=$(pr-pick-rs "$@" 2>&1 >"$new"); then
  rm -f "$new"
  cause=$(printf '%s\n' "$err" | grep . | tail -n 1 | redact | cut -c1-200)
  fail 1 "pr-pick-rs failed for targets $*. Start again with the same targets${cause:+: $cause}"
fi
[ -s "$new" ] || { rm -f "$new"; fail 1 "pr-pick-rs printed an empty pick for targets $*. Start again with the same targets."; }
# jq checks that the pick is one JSON object and adds the warning when there is one.
json=$(jq -c --arg w "$warning" 'if $w == "" then . else . + {warning: $w} end' "$new") ||
  { rm -f "$new"; fail 1 "pick file $new is not one JSON object. Start again with the same targets."; }
mv "$new" "$pick" || { rm -f "$new"; fail 1 "cannot write pick file $pick. Start again with the same targets."; }
jq -cn --arg p "$json" --arg c "$command" \
  '{ok: true, pick: $p, command: $c, error_text: "-", run_code: "-"}'
