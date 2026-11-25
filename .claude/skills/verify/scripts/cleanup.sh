#!/usr/bin/env bash
# Usage: cleanup.sh
# Stops only the instance launch.sh started. Keeps .verify/evidence.
set -uo pipefail
root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
pidfile="$root/.verify/pid"
[[ -f "$pidfile" ]] || { echo "Nothing to clean up."; exit 0; }
pid="$(cat "$pidfile")"
if kill -0 "$pid" 2>/dev/null && [[ "$(ps -o command= -p "$pid")" == "$root/build/"* ]]; then
  kill "$pid"
  echo "Stopped PID $pid"
fi
rm -f "$pidfile"
echo "Evidence kept in $root/.verify/evidence"
