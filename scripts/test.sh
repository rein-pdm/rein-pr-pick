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
