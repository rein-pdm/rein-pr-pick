#!/usr/bin/env bash
# Usage: check-pr.sh <pr-url> <pass>
# Run after pr-handling ends a pass without a block. Check the pull
# request's real state and record the outcome:
#   merged or closed            -> done
#   still open, parent open     -> waiting:<pass> (not counted; the picker
#                                  skips it until the parent is not open)
#   still open, pass below cap  -> reviewed:<pass> (the next pick runs it again)
#   still open, pass at cap     -> open (final)
# Print the outcome. Set REIN_PROJECT_CLEANUP_PR_STATE (and
# REIN_PROJECT_CLEANUP_PARENT_OPEN, a count) to skip the gh calls (tests).
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
[ $# -eq 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || { problem "usage: check-pr.sh <pr-url> <pass>"; exit 2; }
MAX_PASSES=3
state="${REIN_PROJECT_CLEANUP_PR_STATE:-}"
[ -n "$state" ] || state="$(gh pr view "$1" --json state --jq .state)" ||
  { problem "gh failed for $1"; exit 1; }
case "$state" in
  MERGED | CLOSED) outcome="done" ;;
  OPEN)
    # The parent is the open pull request of this repo (not a fork) whose head is this one's base.
    parent="${REIN_PROJECT_CLEANUP_PARENT_OPEN:-}"
    if [ -z "$parent" ]; then
      repo="${1%/pull/*}"; repo="${repo#https://github.com/}"
      base="$(gh pr view "$1" --json baseRefName --jq .baseRefName)" ||
        { problem "gh failed for $1"; exit 1; }
      parent="$(gh pr list -R "$repo" --state open --head "$base" --json isCrossRepository \
        --jq '[.[] | select(.isCrossRepository | not)] | length')" ||
        { problem "gh failed for $1"; exit 1; }
    fi
    if [ "$parent" -gt 0 ]; then outcome="waiting:$2"
    elif [ "$2" -lt "$MAX_PASSES" ]; then outcome="reviewed:$2"; else outcome=open; fi ;;
  *) problem "unknown state: $state"; exit 1 ;;
esac
"$(dirname "$0")/record.sh" "$1" "$outcome"
echo "$outcome"
