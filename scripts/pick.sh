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
    -e 's/([A-Za-z_]*(TOKEN|PASSWORD|SECRET|KEY|COOKIE|AUTHORIZATION|Token|Password|Secret|Key|Cookie|Authorization|token|password|secret|key|cookie|authorization)"?[[:space:]]*[=:][[:space:]]*"?)[^ ",}]+/\1[redacted]/g'
}
# cause: the last stderr line on stdin, redacted, cut to 60 characters so the
# next step and the run code still fit in the error line. When the cut removes
# the last (E_...) code, the head is cut shorter so the code still fits.
cause() {
  grep . | tail -n 1 | redact | jq -Rr '
    if length <= 60 then . else
      ([match("\\(E_[A-Z0-9_]+\\)"; "g")] | last) as $code
      | if $code == null or ($code.offset + $code.length) <= 60 then .[0:60]
        else ($code.string) as $c
          | (.[0:59 - ($c | length)] | sub("\\s*\\((E(_[A-Z0-9_]*)?)?$"; "")) + " " + $c
        end
    end'
}
# fail <exit code> <message>: print the failure object and exit with the code.
# The pick is a placeholder that is not a "none" pick.
fail() {
  text=$(problem_line "$2")
  printf '%s\n' "$text" >&2
  jq -cn --arg p '{"pr":"-","pass":"0","retry":false,"none":false,"warning":"pick failed"}' \
    --arg c "$command" --arg e "$text" --arg r "$run_code" \
    '{ok: false, pick: $p, command: $c, error_text: $e, run_code: $r}'
  exit "$1"
}
# mark: the picker's marking step, with the run id when there is one.
# The tool rev that README.md pins must accept --run: check it before a change of rev.
mark() {
  if [ -n "$run" ]; then
    mark-pr-as-locally-selected-for-work --run "$run" "$@"
  else
    mark-pr-as-locally-selected-for-work "$@"
  fi
}

input=${1:-}
[ -f "$input" ] || fail 2 "usage: pick.sh <input-file>. Write the input file, then run it again."
run=$(sed -n '1{s/^[[:space:]]*//;s/[[:space:]]*$//;p;}' "$input")
targets=$(sed -n 2p "$input")
rm -f "$input"
# A placeholder run id is no run id: it must never reach --run. Case, spaces,
# tabs and quotes do not change what the placeholder means.
norm=$(printf '%s' "$run" | tr -d ' \011"\047' | tr '[:upper:]' '[:lower:]')
case "$norm" in ''|-|none|null|nil|undefined|n/a|na|nan) run= ;; esac
set -f
# shellcheck disable=SC2086 # word splitting is the point: targets are space-separated
set -- $targets
[ $# -ge 1 ] || fail 2 "no targets in input file. Write the targets on line 2, then run it again."
list="$*"

errf=$(mktemp) || fail 1 "cannot make a temp file for the pick. Check that the temp folder is writable, then run again."
trap 'rm -f "$errf"' EXIT
if ! pick=$(mark "$@" 2>"$errf"); then
  c=$(cause < "$errf")
  fail 1 "mark-pr-as-locally-selected-for-work failed for targets $list${c:+: $c}. Start again with the same targets."
fi
redact < "$errf" >&2
[ -n "$pick" ] ||
  fail 1 "mark-pr-as-locally-selected-for-work printed no pick file for targets $list. Start again with the same targets."

# A fresh pick file may belong to another run. It is replaced, and the warning
# goes to stderr and into the JSON.
warning=
if [ -s "$pick" ] && [ -n "$(find "$pick" -mmin -360)" ]; then
  warning="overwriting fresh pick file $(printf '%s' "$pick" | redact) (run code $run_code)"
  echo "pick.sh: warning: $warning" >&2
fi
# The new pick goes to a temp file next to the pick file. The move replaces the
# pick file only after the run succeeds, so a failed run keeps the old one.
new="$pick.$$.tmp"
if ! err=$(pr-pick-rs "$@" 2>&1 >"$new"); then
  rm -f "$new"
  c=$(printf '%s\n' "$err" | cause)
  fail 1 "pr-pick-rs failed for targets $list${c:+: $c}. Start again with the same targets."
fi
[ -z "$err" ] || printf '%s\n' "$err" | redact >&2
[ -s "$new" ] || { rm -f "$new"; fail 1 "pr-pick-rs printed an empty pick for targets $list. Start again with the same targets."; }
# jq checks that the pick is one JSON object with the schema's four keys and
# types. It keeps them in their order and adds the warning when there is one.
json=$(jq -ces --arg w "$warning" 'select(length == 1) | .[0]
  | select((.pr | type) == "string" and (.pass | type) == "string"
      and (.pass | test("^[0-9]+$"))
      and (.retry | type) == "boolean" and (.none | type) == "boolean")
  | {pr, pass, retry, none} + (if $w == "" then {} else {warning: $w} end)' "$new") || {
  rm -f "$new"
  fail 1 "pr-pick-rs printed a bad pick for targets $list. Start again with the same targets."
}
mv "$new" "$pick" || { rm -f "$new"; fail 1 "cannot write pick file $pick. Start again with the same targets."; }
jq -cn --arg p "$json" --arg c "$command" \
  '{ok: true, pick: $p, command: $c, error_text: "-", run_code: "-"}'
