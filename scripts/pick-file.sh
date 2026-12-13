#!/usr/bin/env bash
# Usage: pick-file.sh <target>...
# Print the path of the pick file for these targets: one file per target
# list in the state folder, so concurrent runs on other targets do not
# overwrite each other's pick.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
[ $# -gt 0 ] || { echo "usage: pick-file.sh <owner|owner/repo>..." >&2; exit 2; }
echo "$STATE_DIR/pick-$(printf '%s\n' "$@" | cksum | cut -d' ' -f1).json"
