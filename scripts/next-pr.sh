#!/usr/bin/env bash
# Usage: next-pr.sh <target>...   (target = owner, owner/repo, or its GitHub URL)
# Print {"pr": <url>, "pass": "<n>", "retry": <bool>, "none": false} for the
# next open, non-draft pull request to handle, or
# {"pr": "-", "pass": "0", "retry": false, "none": true}.
# Pick a pull request that is not in today's state, or that is
# "reviewed:N" (still open after pass N). Reviewed ones come first only when
# they changed after their last pass (updatedAt later than the time in $AT).
# Merge-ready ones come first: a reviewed:N pull request that pr-handling's
# pr-state.sh reports as task "merge" (approved) is picked before all others.
# That rank holds once per head sha: a merge-ready pick records its head sha
# in $TRIED, and a pull request still open at that sha (merge refused, or its
# gate cannot run) drops to the back until its head changes.
# Then new ones, then stuck ones ("started:N": the pass N did not finish), and
# last the reviewed ones that did not change. A stuck one is picked once, as
# retry (retry: true); "retry:N" is never picked again.
# Within one rank, a parent comes before its children: a stacked pull request
# (its base branch is the head branch of another open pull request of the
# same repo; a fork's head branch never counts) sorts after the ones below it, by its number of open ancestors.
# The stack comes from one `gh pr list` per repo that appears in the targets.
# "waiting:N" (pass N ended while the parent was open; check-pr.sh does not
# count it) is skipped while the parent is open, then picked as pass N, like
# a new one.
# pass is the number of the pass to run now.
# A gh failure or a bad target exits 1 with no JSON.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
[ $# -gt 0 ] || { echo "usage: next-pr.sh <owner|owner/repo>..." >&2; exit 2; }

parse_targets "$@"
set -- "${TARGETS[@]}"

# Collect every target's output before printing. A failed gh call exits 1
# here, so no partial result reaches the jq stages.
lines=""
for target in "$@"; do
  if [[ "$target" == */* ]]; then
    part=$(gh pr list -R "$target" --state open --limit 1000 --json url,isDraft,updatedAt \
      --jq '.[] | select(.isDraft | not) | [.url, .updatedAt] | @tsv') ||
      { echo "next-pr.sh: gh failed for target $target" >&2; exit 1; }
  else
    part=$(gh search prs --owner "$target" --state open --draft=false --limit 1000 \
      --json url,updatedAt --jq '.[] | [.url, .updatedAt] | @tsv') ||
      { echo "next-pr.sh: gh failed for target $target" >&2; exit 1; }
  fi
  [ -z "$part" ] || lines+="$part"$'\n'
done

# Stack refs of every open pull request, per repo that appears above.
refs=""
for repo in $(printf '%s' "$lines" | sed -nE 's#^https://github.com/([^/]+/[^/]+)/pull/.*#\1#p' | sort -u); do
  part=$(gh pr list -R "$repo" --state open --limit 1000 --json url,baseRefName,headRefName,isCrossRepository,headRefOid \
    --jq '.[] | [.url, .baseRefName, .headRefName, .isCrossRepository, .headRefOid] | @tsv') ||
    { echo "next-pr.sh: gh failed for repo $repo" >&2; exit 1; }
  [ -z "$part" ] || refs+="$part"$'\n'
done

# A failed state check skips that PR; it never stops the picker.
PR_STATE="${REIN_PR_STATE_SH:-$(readlink -f ~/.config/rein/programs/npm/node_modules/pr-handling)/scripts/pr-state.sh}"
ready=""
while IFS=$'\t' read -r u t; do
  [ -n "$u" ] || continue
  s=$(jq -r --arg u "$u" '.[$u] // ""' "$STATE" 2>/dev/null) || continue
  case "$s" in reviewed:*) ;; *) continue;; esac
  task=$(jq -r --arg u "$u" --arg t "$t" '.[$u] | select(.t == $t) | .task // empty' "$READY" 2>/dev/null) || task=""
  if [ -z "$task" ]; then
    out=$(bash "$PR_STATE" "$u" 2>/dev/null) || continue
    task=$(jq -r .task <<<"$out" 2>/dev/null) || task=""
    tmp="$(mktemp)"
    jq --arg u "$u" --arg t "$t" --arg task "$task" '.[$u] = {t: $t, task: $task}' "$READY" >"$tmp"
    mv "$tmp" "$READY"
  fi
  if [ "$task" = merge ]; then ready+="$u"$'\n'; fi
done <<< "$lines"

refs_json=$(printf '%s' "$refs" | jq -R 'split("\t") | {u: .[0], b: .[1], h: .[2], x: (.[3] == "true"), s: (.[4] // "")}' | jq -s .)
next=$(printf '%s' "$lines" | jq -R 'split("\t") | {u: .[0], t: .[1]}' | jq -s -c \
  --slurpfile seen "$STATE" --slurpfile at "$AT" --slurpfile tried "$TRIED" \
  --arg ready "$ready" --argjson refs "$refs_json" '
  ($ready | split("\n")) as $r
  | def repo: sub("/pull/[0-9]+$"; "");
    ($refs | map({key: .u, value: .b}) | from_entries) as $base
  | ($refs | map({key: .u, value: .s}) | from_entries) as $sha
  | ($refs | map(select(.x | not) | {key: ((.u | repo) + " " + .h), value: .u}) | from_entries) as $head
  | def parent: ($base[.] // null) as $b
      | if $b == null then empty else ($head[(repo) + " " + $b] // empty) end;
    def depth: [limit(50; recurse(parent))] | length - 1;
  map(. as $p | $seen[0][$p.u] as $s
    | if $s == null then {pr: $p.u, pass: "1", retry: false, rank: 1}
      elif ($s | startswith("reviewed:")) then
        {pr: $p.u, pass: (($s | ltrimstr("reviewed:") | tonumber) + 1 | tostring),
         retry: false,
         sha: ($sha[$p.u] // ""),
         rank: (if ($r | index($p.u)) != null
                   and (($sha[$p.u] // "") == "" or $tried[0][$p.u] != $sha[$p.u]) then -1
                elif ($r | index($p.u)) != null then 3
                elif $at[0][$p.u] == null or $p.t > $at[0][$p.u] then 0 else 3 end)}
      elif ($s | startswith("waiting:")) then
        if ($p.u | depth) > 0 then empty
        else {pr: $p.u, pass: ($s | ltrimstr("waiting:")), retry: false, rank: 1} end
      elif ($s | startswith("started:")) then
        {pr: $p.u, pass: ($s | ltrimstr("started:")), retry: true, rank: 2}
      else empty end)
  | (sort_by([.rank, (.pr | depth)]) | first) as $next
  | if $next then $next + {none: false}
    else {pr: "-", pass: "0", retry: false, none: true} end')

# Record the head sha of a merge-ready pick, so the same head is not picked
# first again.
sha=$(jq -r 'select(.rank == -1) | .sha // ""' <<<"$next")
if [ -n "$sha" ]; then
  tmp="$(mktemp)"
  jq --arg u "$(jq -r .pr <<<"$next")" --arg s "$sha" '.[$u] = $s' "$TRIED" >"$tmp"
  mv "$tmp" "$TRIED"
fi
jq 'del(.rank, .sha)' <<<"$next"
