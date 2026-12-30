#!/usr/bin/env bash
# Usage: next-pr.sh <target>...   (target = owner, owner/repo, or its GitHub URL)
# Thin wrapper: the picker is pr-pick-rs, a Rust port that must be on PATH
# (https://github.com/rein-pdm/pr-pick-rs). It prints the pick JSON, with the
# same exit codes: 2 for no target, 1 for a bad target or a failed gh call.
command -v pr-pick-rs >/dev/null 2>&1 || { echo "next-pr.sh: pr-pick-rs is not on PATH" >&2; exit 1; }
exec pr-pick-rs "$@"
