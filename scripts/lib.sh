# shellcheck shell=bash
# Shared helpers for the scripts. Source it; do not run it.
set -euo pipefail

STATE_DIR="${REIN_PROJECT_CLEANUP_STATE:-$HOME/.config/rein/project-cleanup}"
mkdir -p "$STATE_DIR"
# One state file per run, named by the UTC day the run started. record.sh
# writes that day to $RUN on every record, so the age of $RUN is the run's
# idle time. report.sh removes $RUN at the end of the run. Keys are the links
# of pull requests and issues.
RUN="$STATE_DIR/run"
DAY="$(date -u +%F)"
# shortcut: a run with no record for 6 hours counts as over, upgrade when a pass can wait longer than that between records.
if [ -n "$(find "$RUN" -mmin -360 2>/dev/null)" ]; then
  run_day="$(cat "$RUN" 2>/dev/null || true)"
  if [ -n "$run_day" ]; then DAY="$run_day"; fi
fi
STATE="$STATE_DIR/$DAY.json"
[ -f "$STATE" ] || echo '{}' >"$STATE"
# The time (UTC, ISO) each link was last recorded.
AT="${STATE%.json}.at.json"
[ -f "$AT" ] || echo '{}' >"$AT"
# Cached pr-state tasks per link, keyed by the PR's updatedAt.
READY="${STATE%.json}.ready.json"
[ -f "$READY" ] || echo '{}' >"$READY"
# The head sha each link had when it was last picked as merge-ready.
TRIED="${STATE%.json}.tried.json"
[ -f "$TRIED" ] || echo '{}' >"$TRIED"
# parse_targets <target>...: set TARGETS to each target as owner or
# owner/repo. A GitHub URL (https://github.com/owner[/repo], with an optional
# trailing slash or .git) is cut down to that form. Any other target exits 1.
parse_targets() {
  TARGETS=()
  local raw t re='^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)?$'
  for raw in "$@"; do
    t="${raw#http*://}"; t="${t#www.}"; t="${t#github.com/}"
    t="${t%/}"; t="${t%.git}"
    [[ "$t" =~ $re ]] || { echo "$(basename "$0"): bad target $raw" >&2; exit 1; }
    TARGETS+=("$t")
  done
}
