#!/bin/sh
# Offline test of check-pr.sh and record.sh with a temp state folder. The picker
# (pr-pick-rs) is tested in its own repository. Prints each mismatch and exits 1
# when one fails.
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/state"
state="$tmp/state/$(date -u +%F).json"
at="$tmp/state/$(date -u +%F).at.json"
P=https://github.com/o/r/pull
fail=0

# check_pr <name> <pr-state> <parent-count> <pass> <expected-outcome>:
# check-pr.sh records the outcome in the state file.
check_pr() {
  echo '{}' > "$state"
  got=$(REIN_PROJECT_CLEANUP_STATE="$tmp/state" REIN_PROJECT_CLEANUP_PR_STATE="$2" \
    REIN_PROJECT_CLEANUP_PARENT_OPEN="$3" "$here/check-pr.sh" "$P/1" "$4")
  rec=$(jq -r --arg u "$P/1" '.[$u]' "$state")
  if [ "$got" != "$5" ] || [ "$rec" != "$5" ]; then
    echo "FAIL $1: got $got (recorded $rec), want $5"
    fail=1
  fi
}
check_pr "open with parent waits" OPEN 1 3 waiting:3
check_pr "open without parent reviewed" OPEN 0 1 reviewed:1
check_pr "open without parent at cap" OPEN 0 3 open
check_pr "merged is done" MERGED 1 1 done

# gh_msg <name> <regex> <command...>: the command must exit 1 and print on
# stderr a line that matches <regex>. Its stdout is not checked.
gh_msg() {
  name=$1 re=$2; shift 2
  err=$("$@" 2>&1 >/dev/null) && code=0 || code=$?
  if [ "$code" -ne 1 ] || ! printf '%s\n' "$err" | grep -Eq "$re"; then
    echo "FAIL $name: exit $code, stderr [$err]"
    fail=1
  fi
}
# A stub gh for check-pr.sh: the state, baseRefName and pr list calls each
# fail when their CHK_*_FAIL variable is set. The state is OPEN.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'STUB'
#!/bin/sh
case "$*" in
  *"--json state"*) [ -z "${CHK_STATE_FAIL:-}" ] || exit 1; echo OPEN;;
  *baseRefName*) [ -z "${CHK_BASE_FAIL:-}" ] || exit 1; echo main;;
  *) [ -z "${CHK_LIST_FAIL:-}" ] || exit 1; echo 0;;
esac
STUB
chmod +x "$tmp/bin/gh"
CHECK_RE='^check-pr\.sh: gh failed for .* \(run code check-pr-[0-9]+-[0-9]+\)$'
gh_msg "check-pr state gh failure has run code" "$CHECK_RE" \
  env -u REIN_PROJECT_CLEANUP_PR_STATE -u REIN_PROJECT_CLEANUP_PARENT_OPEN \
  PATH="$tmp/bin:$PATH" CHK_STATE_FAIL=1 REIN_PROJECT_CLEANUP_STATE="$tmp/state" \
  "$here/check-pr.sh" "$P/1" 1
gh_msg "check-pr baseRefName gh failure has run code" "$CHECK_RE" \
  env -u REIN_PROJECT_CLEANUP_PR_STATE -u REIN_PROJECT_CLEANUP_PARENT_OPEN \
  PATH="$tmp/bin:$PATH" CHK_BASE_FAIL=1 REIN_PROJECT_CLEANUP_STATE="$tmp/state" \
  "$here/check-pr.sh" "$P/1" 1
gh_msg "check-pr pr list gh failure has run code" "$CHECK_RE" \
  env -u REIN_PROJECT_CLEANUP_PR_STATE -u REIN_PROJECT_CLEANUP_PARENT_OPEN \
  PATH="$tmp/bin:$PATH" CHK_LIST_FAIL=1 REIN_PROJECT_CLEANUP_STATE="$tmp/state" \
  "$here/check-pr.sh" "$P/1" 1

REIN_PROJECT_CLEANUP_STATE="$tmp/state" "$here/record.sh" "$P/9" "reviewed:1"
got_at=$(jq -r --arg k "$P/9" '.[$k]' "$at")
if ! printf '%s\n' "$got_at" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$'; then
  echo "FAIL record writes time: got $got_at"
  fail=1
fi

# A long pass: the run file is fresh and the state file is old. Records
# stay in the run's file across midnight UTC.
printf '2000-01-01\n' > "$tmp/state/run"
echo '{}' > "$tmp/state/2000-01-01.json"
touch -t 200001010000 "$tmp/state/2000-01-01.json"
REIN_PROJECT_CLEANUP_STATE="$tmp/state" "$here/record.sh" "$P/10" "done"
REIN_PROJECT_CLEANUP_STATE="$tmp/state" "$here/record.sh" "$P/12" "done"
if [ "$(jq -r --arg k "$P/10" '.[$k]' "$tmp/state/2000-01-01.json")" != "done" ] \
  || [ "$(jq -r --arg k "$P/12" '.[$k]' "$tmp/state/2000-01-01.json")" != "done" ] \
  || [ "$(jq -r --arg k "$P/12" '.[$k]' "$state")" != null ]; then
  echo "FAIL long pass keeps one state file"
  fail=1
fi
# A crashed run: the run file is stale. A same-day run starts today's file.
printf '2000-01-01\n' > "$tmp/state/run"
touch -t 200001010000 "$tmp/state/run"
REIN_PROJECT_CLEANUP_STATE="$tmp/state" "$here/record.sh" "$P/11" "done"
if [ "$(jq -r --arg k "$P/11" '.[$k]' "$state")" != "done" ] \
  || [ "$(jq -r --arg k "$P/11" '.[$k]' "$tmp/state/2000-01-01.json")" != null ]; then
  echo "FAIL stale run file is ignored"
  fail=1
fi
[ "$fail" -eq 0 ] && echo "ok: record and check tests passed"

# pick.sh tests. main.rein has the agent write the run id and the targets to
# an input file, then run `sh scripts/pick.sh <file>`. Each test writes that
# file and runs the same command in bash, in this program's folder, with stub
# mark-pr-as-locally-selected-for-work and pr-pick-rs on PATH.
mkdir -p "$tmp/picks"
cat > "$tmp/bin/mark-pr-as-locally-selected-for-work" <<'STUB'
#!/bin/sh
[ -z "${MARK_FAIL:-}" ] || { printf '%s\n' "$MARK_FAIL" >&2; exit 1; }
[ -z "${MARK_EMPTY:-}" ] || exit 0
[ -z "${MARK_NOISE:-}" ] || printf '%s\n' "$MARK_NOISE" >&2
printf '%s\n' "$PICK_DIR/pick-$(printf '%s' "$*" | cksum | cut -d' ' -f1).json"
STUB
cat > "$tmp/bin/pr-pick-rs" <<'STUB'
#!/bin/sh
[ -z "${PICK_FAIL:-}" ] || { printf '%s\n' "$PICK_FAIL" >&2; exit 1; }
[ -z "${PICK_WARN:-}" ] || printf '%s\n' "$PICK_WARN" >&2
[ -z "${PICK_EMPTY:-}" ] || exit 0
[ -z "${PICK_OUT:-}" ] || { printf '%s\n' "$PICK_OUT"; exit 0; }
echo '{"pr":"https://github.com/o/r/pull/1","pass":"1","retry":false,"none":false}'
STUB
chmod +x "$tmp/bin/mark-pr-as-locally-selected-for-work" "$tmp/bin/pr-pick-rs"
export PATH="$tmp/bin:$PATH" PICK_DIR="$tmp/picks"

# check_pick <name> <want-exit> <run> <targets>: write the input file, then run
# the command. Its stdout is in $tmp/out and its stderr in $tmp/err.
check_pick() {
  name=$1 want=$2 run=$3 targets=$4
  n=$((${n:-0} + 1))
  input="$tmp/pick-input-$n.txt"
  printf '%s\n%s\n' "$run" "$targets" > "$input"
  cmd="sh scripts/pick.sh $input"
  (cd "$here/.." && bash -c "$cmd") >"$tmp/out" 2>"$tmp/err" && code=0 || code=$?
  if [ "$code" -ne "$want" ]; then
    echo "FAIL $name: exit $code, want $want, stderr [$(cat "$tmp/err")]"
    fail=1
  fi
  [ ! -e "$input" ] || { echo "FAIL $name: input file kept"; fail=1; }
}
check_pick "pick unset run" 0 "" o/r
grep -q pull/1 "$tmp/out" || { echo "FAIL pick unset run output"; fail=1; }
check_pick "pick normal run" 0 run-abc123 "o/r tupe12334"
grep -q pull/1 "$tmp/out" || { echo "FAIL pick normal run output"; fail=1; }
for ph in none - None NONE null NULL Null nil NIL undefined Undefined n/a N/A NaN; do
  check_pick "pick placeholder $ph is no run" 0 "$ph" o/r
  [ ! -e "$PICK_DIR/pick-$(printf '%s' "--run $ph o/r" | cksum | cut -d' ' -f1).json" ] ||
    { echo "FAIL pick placeholder $ph reached --run"; fail=1; }
done
# Spaces and quotes around a placeholder are still a placeholder.
check_pick "pick quoted placeholder is no run" 0 ' "NONE" ' o/r
[ ! -e "$PICK_DIR/pick-$(printf '%s' '--run "NONE" o/r' | cksum | cut -d' ' -f1).json" ] ||
  { echo "FAIL pick quoted placeholder reached --run"; fail=1; }
check_pick "pick hostile run is inert" 0 "x; touch $tmp/injected" o/r
[ ! -e "$tmp/injected" ] || { echo "FAIL pick hostile run ran injected command"; fail=1; }
PICK_FAIL="gh failed: boom" check_pick "pick picker failure" 1 run-abc123 o/r
grep -Eq '^pick\.sh: pr-pick-rs failed for targets o/r: gh failed: boom\. Start again with the same targets\. \(run code pick-[0-9]+-[0-9]+\)$' "$tmp/err" ||
  { echo "FAIL pick picker failure text: [$(cat "$tmp/err")]"; fail=1; }
# The cause line is redacted: no token, key, cookie, password or URL credential.
PICK_FAIL='gh failed: https://u:pw@x.example token=abc123 ghp_zz9 password: hunter2 Bearer tok9 GITHUB_TOKEN=gt1 "api_key": "kk7"' \
  check_pick "pick redacts cause" 1 run-abc123 o/r
if grep -Eq 'u:pw@|abc123|ghp_zz9|hunter2|tok9|gt1|kk7' "$tmp/err" || ! grep -q '\[redacted\]' "$tmp/err"; then
  echo "FAIL pick cause not redacted: [$(cat "$tmp/err")]"; fail=1
fi
# The cause is redacted before it is cut: a secret across the 60 cut never shows.
long=$(printf '%190s' '' | tr ' ' a)
PICK_FAIL="$long token=supersecretvalue" check_pick "pick long cause redacts across cut" 1 run-abc123 o/r
if grep -q 'super' "$tmp/err" || ! jq -e '.error_text | length <= 200' "$tmp/out" >/dev/null ||
  grep -q 'super' "$tmp/out"; then
  echo "FAIL pick long cause leaks across cut"; fail=1
fi
# The picker's warning on stderr is redacted on success too.
PICK_WARN="warn token=abc123" check_pick "pick picker warning redacted" 0 picker-warn-1 o/r
if grep -q abc123 "$tmp/err" || ! grep -q 'token=\[redacted\]' "$tmp/err"; then
  echo "FAIL pick picker warning not redacted: [$(cat "$tmp/err")]"; fail=1
fi
# The code at the end of a picker message stays in the error text.
PICK_FAIL='pr-pick-rs: gh failed for rein-pdm, see the gh message above (E_GH): exit status: 1' \
  check_pick "pick keeps error code" 1 run-abc123 o/r
jq -e '.error_text | contains("(E_GH)") and length <= 200' "$tmp/out" >/dev/null ||
  { echo "FAIL pick error code lost: [$(cat "$tmp/out")]"; fail=1; }
# A long target list keeps the next step and the run code in the error text.
long_targets="o/r $(printf '%190s' '' | tr ' ' a)"
PICK_FAIL=boom check_pick "pick long targets keep next step" 1 run-abc123 "$long_targets"
jq -e '.error_text | contains("Start again with the same targets.") and contains("(run code pick-")' "$tmp/out" >/dev/null ||
  { echo "FAIL pick long targets lose next step or run code: [$(cat "$tmp/out")]"; fail=1; }
PICK_EMPTY=1 check_pick "pick empty file" 1 run-abc123 o/r
grep -q 'printed an empty pick .* (run code pick-' "$tmp/err" || { echo "FAIL pick empty file text"; fail=1; }
# Every failure prints one JSON object with ok false and a placeholder that is not a none pick.
jq -e '.ok == false and (.pick | fromjson | .none == false) and (.error_text | contains("empty pick"))' "$tmp/out" >/dev/null ||
  { echo "FAIL pick failure object: [$(cat "$tmp/out")]"; fail=1; }
# A pick with a missing or mistyped key, or two picks, is a failure.
for bad in '{}' '[]' 'not json' '{"pr":"-","pass":1,"retry":false}' \
  '{"pr":"-","pass":1.5,"retry":false,"none":false}' \
  '{"pr":"-","pass":1,"retry":false,"none":true} {}'; do
  PICK_OUT="$bad" check_pick "pick bad output $bad" 1 run-abc123 o/r
  jq -e '.ok == false and (.error_text | contains("printed a bad pick") and contains("(run code pick-"))' "$tmp/out" >/dev/null ||
    { echo "FAIL pick bad output $bad: [$(cat "$tmp/out")]"; fail=1; }
done
# The cause is cut at a character, not at a byte.
LC_ALL=C.UTF-8 PICK_FAIL="a$(printf '\303\251%.0s' $(seq 80))" check_pick "pick multibyte cause" 1 run-abc123 o/r
iconv -f UTF-8 -t UTF-8 "$tmp/err" >/dev/null 2>&1 && ! grep -q "$(printf '\357\277\275')" "$tmp/out" ||
  { echo "FAIL pick multibyte cause is broken: [$(cat "$tmp/err")]"; fail=1; }
# Spaces around a run id do not reach --run.
check_pick "pick run id is trimmed" 0 '  trim-1  ' o/r
[ ! -e "$PICK_DIR/pick-$(printf '%s' '--run   trim-1   o/r' | cksum | cut -d' ' -f1).json" ] &&
  [ -e "$PICK_DIR/pick-$(printf '%s' '--run trim-1 o/r' | cksum | cut -d' ' -f1).json" ] ||
  { echo "FAIL pick run id not trimmed"; fail=1; }
# A mark failure and an empty mark output are both failures with their own text.
MARK_FAIL="mark boom" check_pick "pick mark failure" 1 run-abc123 o/r
jq -e '.ok == false and (.error_text | contains("mark-pr-as-locally-selected-for-work failed"))' "$tmp/out" >/dev/null ||
  { echo "FAIL pick mark failure object: [$(cat "$tmp/out")]"; fail=1; }
# The mark cause is redacted and shown with the next step.
MARK_FAIL="mark token=abc123" check_pick "pick mark cause redacted" 1 run-abc123 o/r
if grep -q abc123 "$tmp/err" || ! grep -q 'token=\[redacted\]\. Start again' "$tmp/err"; then
  echo "FAIL pick mark cause not redacted: [$(cat "$tmp/err")]"; fail=1
fi
MARK_EMPTY=1 check_pick "pick mark empty output" 1 run-abc123 o/r
grep -q 'printed no pick file for targets o/r\. Start again .* (run code pick-' "$tmp/err" ||
  { echo "FAIL pick mark empty output text: [$(cat "$tmp/err")]"; fail=1; }
# The mark tool's stderr is redacted on success too.
MARK_NOISE="mark token=abc123" check_pick "pick mark stderr redacted on success" 0 noise-1 o/r
if grep -q abc123 "$tmp/err" || ! grep -q 'token=\[redacted\]' "$tmp/err"; then
  echo "FAIL pick mark stderr not redacted: [$(cat "$tmp/err")]"; fail=1
fi
# A failed run keeps the fresh pick file of another run.
keep="$PICK_DIR/pick-$(printf '%s' '--run keep-1 o/r' | cksum | cut -d' ' -f1).json"
echo '{"keep":true}' > "$keep"
PICK_FAIL=boom check_pick "pick failure keeps fresh pick" 1 keep-1 o/r
[ "$(cat "$keep")" = '{"keep":true}' ] || { echo "FAIL pick failure replaced fresh pick"; fail=1; }
# A fresh pick file of the same run id is replaced, with a warning.
echo '{}' > "$PICK_DIR/pick-$(printf '%s' '--run warn-1 o/r' | cksum | cut -d' ' -f1).json"
check_pick "pick warns on fresh file" 0 warn-1 o/r
grep -q 'warning: overwriting fresh pick file' "$tmp/err" || { echo "FAIL pick warning missing"; fail=1; }
jq -e '.pick | fromjson | .warning | test("overwriting fresh pick file")' "$tmp/out" >/dev/null ||
  { echo "FAIL pick warning not in JSON: [$(cat "$tmp/out")]"; fail=1; }
# The failure question shows no internal program code.
grep -q 'Program code' "$here/../main.rein" &&
  { echo "FAIL main.rein failure question shows program code"; fail=1; }
# The pick schema: rein rejects ok true with an empty pick or {}, and accepts a
# valid pick. The steps run through the installed rein, with no command run.
step() { rein step --root "$here/.." --input targets=o/r --input run=run-abc --json "$@"; }
clock=$(step | jq -c .clock) || { echo "FAIL rein step start"; fail=1; }
for bad in '{"ok":true,"pick":"","command":"-","error_text":"-","run_code":"-"}' \
  '{"ok":true,"pick":"{}","command":"-","error_text":"-","run_code":"-"}'; do
  step --clock "$clock" --answer "main.outcome=$bad" | jq -e '.kind == "error"' >/dev/null ||
    { echo "FAIL schema accepts $bad"; fail=1; }
done
good='{"ok":true,"pick":"{\"pr\":\"https://github.com/o/r/pull/1\",\"pass\":\"1\",\"retry\":false,\"none\":false}","command":"-","error_text":"-","run_code":"-"}'
step --clock "$clock" --answer "main.outcome=$good" | jq -e '.kind == "done"' >/dev/null ||
  { echo "FAIL schema rejects a valid pick"; fail=1; }
# The real failure output is a valid outcome too.
PICK_FAIL=boom check_pick "pick failure object" 1 run-abc123 o/r
step --clock "$clock" --answer "main.outcome=$(cat "$tmp/out")" | jq -e '.kind == "done"' >/dev/null ||
  { echo "FAIL schema rejects the failure object: [$(cat "$tmp/out")]"; fail=1; }
# pick.sh keeps the schema's key order and drops extra keys from the picker.
PICK_OUT='{"none":false,"retry":false,"extra":1,"pass":"2","pr":"https://github.com/o/r/pull/2"}' \
  check_pick "pick reorders keys" 0 run-abc123 o/r
jq -e '.pick | fromjson | keys_unsorted == ["pr","pass","retry","none"] and .pass == "2"' "$tmp/out" >/dev/null ||
  { echo "FAIL pick key order: [$(cat "$tmp/out")]"; fail=1; }
step --clock "$clock" --answer "main.outcome=$(cat "$tmp/out")" | jq -e '.kind == "done"' >/dev/null ||
  { echo "FAIL schema rejects the reordered pick"; fail=1; }
# A warning with a quote in the pick path is a valid pick.
qpick=$(jq -cn '{pr:"https://github.com/o/r/pull/3",pass:"1",retry:false,none:false,warning:"overwriting \"x\""}')
qout=$(jq -cn --arg p "$qpick" '{ok:true,pick:$p,command:"-",error_text:"-",run_code:"-"}')
step --clock "$clock" --answer "main.outcome=$qout" | jq -e '.kind == "done"' >/dev/null ||
  { echo "FAIL schema rejects a warning with a quote"; fail=1; }
[ "$fail" -eq 0 ] && echo "ok: pick tests passed"
exit "$fail"
