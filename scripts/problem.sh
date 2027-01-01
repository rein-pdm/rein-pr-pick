# shellcheck shell=bash
# Shared by the scripts: the run code and the error line. Source it; do not run it.
# One run code per run: the script name and the start time and process id.
run_code="$(basename "$0" .sh)-$(date +%s)-$$"
# problem_line <message>: the error line for the script, with its run code.
problem_line() { echo "$(basename "$0"): $1 (run code $run_code)"; }
problem() { problem_line "$1" >&2; }
