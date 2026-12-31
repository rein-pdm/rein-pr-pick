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
exit "$fail"
