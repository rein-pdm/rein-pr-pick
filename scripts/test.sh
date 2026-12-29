#!/bin/sh
# Offline test of next-pr.sh, check-pr.sh and record.sh with a stub gh and a
# temp state folder. Prints each mismatch and exits 1 when one fails.
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/state"
cat > "$tmp/bin/gh" <<'STUB'
#!/bin/sh
# A stub gh: prints the lines in $STUB_URLS as --jq would. Issue lookups
# print only the url column, or, when $STUB_JSON is set, apply the --jq
# filter to it. STUB_FAIL=1 makes every call fail.
[ -z "${STUB_FAIL:-}" ] || exit 1
case "$*" in
  *issue*)
    if [ -n "${STUB_JSON:-}" ]; then
      while [ $# -gt 0 ]; do
        [ "$1" = --jq ] && { jq -r "$2" "$STUB_JSON"; exit; }
        shift
      done
    fi
    cut -f1 "$STUB_URLS";;
  *baseRefName*) cat "${STUB_REFS:-/dev/null}";;
  *) cat "$STUB_URLS";;
esac
STUB
chmod +x "$tmp/bin/gh"
cp "$tmp/bin/gh" "$tmp/bin/gh.orig"
# A stub pr-state.sh: task "merge" for each url listed in $READY_FILE.
cat > "$tmp/bin/pr-state.sh" <<'STUB'
#!/bin/sh
if grep -qxF "$1" "$READY_FILE"; then
  echo '{"task":"merge","review":"agent approved"}'
else
  echo '{"task":"review","review":"no review"}'
fi
echo "$1" >> "$CALLS_FILE"
STUB
export REIN_PR_STATE_SH="$tmp/bin/pr-state.sh" READY_FILE="$tmp/ready" CALLS_FILE="$tmp/calls"
state="$tmp/state/$(date -u +%F).json"
at="$tmp/state/$(date -u +%F).at.json"
fail=0
# check <name> <script> <state-json> <urls> <expected-json> [<at-json>] [<merge-ready-urls>] [<refs>]
# Each url in <urls> is "url" or "url@time" (time defaults to 2000-01-01).
# The merge-ready urls are the ones the pr-state stub reports as "merge".
# <refs> are the stack lines "url base head", separated by ";" (default none).
check() {
  printf '%s' "$3" > "$state"
  rm -f "${state%.json}.ready.json" "${state%.json}.tried.json"
  for tok in $4; do
    case "$tok" in
      *@*) printf '%s\t%s\n' "${tok%@*}" "${tok#*@}";;
      *) printf '%s\t%s\n' "$tok" 2000-01-01T00:00:00Z;;
    esac
  done > "$tmp/urls"
  : > "$READY_FILE"
  for u in ${7:-}; do echo "$u" >> "$READY_FILE"; done
  printf '%s' "${8:-}" | tr ';' '\n' | tr ' ' '\t' > "$tmp/refs"
  if [ -n "${6:-}" ]; then printf '%s' "$6" > "$at"; else echo '{}' > "$at"; fi
  got=$(PATH="$tmp/bin:$PATH" STUB_URLS="$tmp/urls" STUB_REFS="$tmp/refs" \
    REIN_PROJECT_CLEANUP_STATE="$tmp/state" "$here/$2" o | jq -c .)
  if [ "$got" != "$5" ]; then
    echo "FAIL $1: got $got, want $5"
    fail=1
  fi
}
P=https://github.com/o/r/pull
pr_none='{"pr":"-","pass":"0","retry":false,"none":true}'

check "reviewed first" next-pr.sh \
  "{\"$P/1\":\"reviewed:1\"}" "$P/2 $P/1" \
  "{\"pr\":\"$P/1\",\"pass\":\"2\",\"retry\":false,\"none\":false}"
check "new before stuck" next-pr.sh \
  "{\"$P/3\":\"started:1\"}" "$P/3 $P/2" \
  "{\"pr\":\"$P/2\",\"pass\":\"1\",\"retry\":false,\"none\":false}"
check "stuck picked as retry" next-pr.sh \
  "{\"$P/3\":\"started:1\"}" "$P/3" \
  "{\"pr\":\"$P/3\",\"pass\":\"1\",\"retry\":true,\"none\":false}"
check "retry never picked" next-pr.sh \
  "{\"$P/4\":\"retry:1\"}" "$P/4" "$pr_none"
check "retry skipped, new next" next-pr.sh \
  "{\"$P/4\":\"retry:1\"}" "$P/4 $P/5" \
  "{\"pr\":\"$P/5\",\"pass\":\"1\",\"retry\":false,\"none\":false}"
check "all handled" next-pr.sh \
  "{\"$P/6\":\"done\",\"$P/7\":\"open\",\"$P/8\":\"blocked\"}" \
  "$P/6 $P/7 $P/8" "$pr_none"
check "reviewed changed first" next-pr.sh \
  "{\"$P/1\":\"reviewed:1\"}" "$P/2 $P/1@2026-01-03T00:00:00Z" \
  "{\"pr\":\"$P/1\",\"pass\":\"2\",\"retry\":false,\"none\":false}" \
  "{\"$P/1\":\"2026-01-02T00:00:00Z\"}"
check "reviewed unchanged after new" next-pr.sh \
  "{\"$P/1\":\"reviewed:1\"}" "$P/2 $P/1@2026-01-01T00:00:00Z" \
  "{\"pr\":\"$P/2\",\"pass\":\"1\",\"retry\":false,\"none\":false}" \
  "{\"$P/1\":\"2026-01-02T00:00:00Z\"}"
check "reviewed unchanged after stuck" next-pr.sh \
  "{\"$P/1\":\"reviewed:1\",\"$P/3\":\"started:1\"}" "$P/1@2026-01-01T00:00:00Z $P/3" \
  "{\"pr\":\"$P/3\",\"pass\":\"1\",\"retry\":true,\"none\":false}" \
  "{\"$P/1\":\"2026-01-02T00:00:00Z\"}"
check "reviewed unchanged last resort" next-pr.sh \
  "{\"$P/1\":\"reviewed:1\"}" "$P/1@2026-01-01T00:00:00Z" \
  "{\"pr\":\"$P/1\",\"pass\":\"2\",\"retry\":false,\"none\":false}" \
  "{\"$P/1\":\"2026-01-02T00:00:00Z\"}"
check "merge-ready reviewed first" next-pr.sh \
  "{\"$P/1\":\"reviewed:1\",\"$P/3\":\"started:1\"}" "$P/2 $P/1@2026-01-01T00:00:00Z $P/3" \
  "{\"pr\":\"$P/1\",\"pass\":\"2\",\"retry\":false,\"none\":false}" \
  "{\"$P/1\":\"2026-01-02T00:00:00Z\"}" "$P/1"
check "not ready stays last" next-pr.sh \
  "{\"$P/1\":\"reviewed:1\",\"$P/3\":\"started:1\"}" "$P/2 $P/1@2026-01-01T00:00:00Z $P/3" \
  "{\"pr\":\"$P/2\",\"pass\":\"1\",\"retry\":false,\"none\":false}" \
  "{\"$P/1\":\"2026-01-02T00:00:00Z\"}" ""
# Stack: 3 (base main) <- 2 (base b3) <- 1 (base b2). Parents go first.
stack="$P/1 b2 b1 false;$P/2 b3 b2 false;$P/3 main b3 false"
check "parent before children" next-pr.sh \
  '{}' "$P/1 $P/2 $P/3" \
  "{\"pr\":\"$P/3\",\"pass\":\"1\",\"retry\":false,\"none\":false}" "" "" "$stack"
check "depth only breaks rank ties" next-pr.sh \
  "{\"$P/3\":\"started:1\"}" "$P/1 $P/2 $P/3" \
  "{\"pr\":\"$P/2\",\"pass\":\"1\",\"retry\":false,\"none\":false}" "" "" "$stack"
check "waiting skipped while parent open" next-pr.sh \
  "{\"$P/2\":\"waiting:1\",\"$P/3\":\"done\"}" "$P/2 $P/3" "$pr_none" "" "" "$stack"
check "waiting picked once parent is gone" next-pr.sh \
  "{\"$P/2\":\"waiting:2\",\"$P/3\":\"done\"}" "$P/2" \
  "{\"pr\":\"$P/2\",\"pass\":\"2\",\"retry\":false,\"none\":false}" "" "" "$P/2 main b2 false"
check "fork head is no parent" next-pr.sh \
  "{\"$P/1\":\"done\",\"$P/2\":\"waiting:1\"}" "$P/1 $P/2" \
  "{\"pr\":\"$P/2\",\"pass\":\"1\",\"retry\":false,\"none\":false}" "" "" "$P/1 main main true;$P/2 main fix false"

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

# expect_fail <name> <script> <target> [<STUB_FAIL value>]
# The run must exit 1 and print nothing on stdout.
expect_fail() {
  out=$(PATH="$tmp/bin:$PATH" STUB_URLS="$tmp/urls" STUB_FAIL="${4:-}" \
    REIN_PROJECT_CLEANUP_STATE="$tmp/state" "$here/$2" "$3" 2>/dev/null) && code=0 || code=$?
  if [ "$code" -ne 1 ] || [ -n "$out" ]; then
    echo "FAIL $1: exit $code, stdout [$out]"
    fail=1
  fi
}
printf '%s\t%s\n' "$P/1" 2000-01-01T00:00:00Z > "$tmp/urls"
expect_fail "bad target pr" next-pr.sh "version=v0.5.0"
expect_fail "gh failure pr" next-pr.sh o 1
expect_fail "bad url target" next-pr.sh "https://gitlab.com/o/r/x"
# A GitHub URL target is cut down to owner/repo, so gh gets -R o/r.
cat > "$tmp/bin/gh" <<'STUB'
#!/bin/sh
echo "$*" > "$GH_ARGS"
STUB
for t in https://github.com/o/r https://github.com/o/r/ https://github.com/o/r.git; do
  PATH="$tmp/bin:$PATH" GH_ARGS="$tmp/gh_args" REIN_PROJECT_CLEANUP_STATE="$tmp/state" \
    "$here/next-pr.sh" "$t" >/dev/null 2>&1 || { echo "FAIL url target $t: exit $?"; fail=1; }
  grep -q -- "-R o/r " "$tmp/gh_args" || { echo "FAIL url target $t: gh got $(cat "$tmp/gh_args")"; fail=1; }
done
cp "$tmp/bin/gh.orig" "$tmp/bin/gh"

# A second run with the same updatedAt reuses the cached task: no new pr-state call.
printf '%s' "{\"$P/1\":\"reviewed:1\"}" > "$state"
rm -f "${state%.json}.ready.json"
printf '%s\t%s\n' "$P/1" 2026-01-02T00:00:00Z > "$tmp/urls"
: > "$READY_FILE"
echo "$P/1" >> "$READY_FILE"
: > "$tmp/calls"
picker() {
  PATH="$tmp/bin:$PATH" STUB_URLS="$tmp/urls" REIN_PROJECT_CLEANUP_STATE="$tmp/state" \
    "$here/next-pr.sh" o >/dev/null
}
picker
first=$(wc -l <"$tmp/calls")
picker
second=$(wc -l <"$tmp/calls")
if [ "$first" -ne 1 ] || [ "$second" -ne "$first" ]; then
  echo "FAIL pr-state cache: calls $first then $second"
  fail=1
fi

# A merge-ready pick holds first place once per head sha. Picked again at the
# same sha (merge refused, or its gate cannot run), it drops behind a new PR.
# A new head sha makes it first again.
printf '%s' "{\"$P/1\":\"reviewed:1\"}" > "$state"
rm -f "${state%.json}.ready.json" "${state%.json}.tried.json"
printf '%s\t%s\n' "$P/1" 2026-01-02T00:00:00Z "$P/2" 2026-01-02T00:00:00Z > "$tmp/urls"
: > "$READY_FILE"
echo "$P/1" >> "$READY_FILE"
printf '%s\tmain\tb1\tfalse\taaa\n' "$P/1" > "$tmp/refs"
pick() {
  PATH="$tmp/bin:$PATH" STUB_URLS="$tmp/urls" STUB_REFS="$tmp/refs" \
    REIN_PROJECT_CLEANUP_STATE="$tmp/state" "$here/next-pr.sh" o | jq -r .pr
}
for want in "$P/1" "$P/2" "$P/2"; do
  got=$(pick)
  [ "$got" = "$want" ] || { echo "FAIL merge-ready once per sha: got $got, want $want"; fail=1; }
done
printf '%s\tmain\tb1\tfalse\tbbb\n' "$P/1" > "$tmp/refs"
got=$(pick)
[ "$got" = "$P/1" ] || { echo "FAIL merge-ready new sha first: got $got, want $P/1"; fail=1; }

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
[ "$fail" -eq 0 ] && echo "ok: picker tests passed"
exit "$fail"
