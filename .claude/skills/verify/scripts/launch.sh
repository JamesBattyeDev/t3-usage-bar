#!/usr/bin/env bash
# Usage: launch.sh [fixture-dir]
# Builds the repo copy, launches it against fixture data, waits for its menu bar items, prints the PID.
# For a fixture folder that should produce zero pills, set ALLOW_EMPTY=1: ready then means "process alive for 3 s".
set -euo pipefail
root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
fixtures="$(cd "${1:-$root/.claude/skills/verify/fixtures/mixed}" && pwd)"
state="$root/.verify"
mkdir -p "$state"
if [[ -f "$state/pid" ]] && kill -0 "$(cat "$state/pid")" 2>/dev/null; then
  echo "A verify instance is already running (PID $(cat "$state/pid")). Run cleanup.sh first." >&2
  exit 1
fi
"$root/build.sh" >/dev/null
T3_USAGE_CACHE_DIR="$fixtures" "$root/build/T3 Usage Bar.app/Contents/MacOS/T3UsageBar" >"$state/app.log" 2>&1 &
pid=$!
echo "$pid" > "$state/pid"
if [[ "${ALLOW_EMPTY:-}" == 1 ]]; then
  sleep 3
  kill -0 "$pid" 2>/dev/null && { echo "$pid"; exit 0; }
  echo "App exited during startup. See $state/app.log" >&2
  exit 1
fi
for _ in $(seq 1 30); do
  count="$(osascript -e "tell application \"System Events\" to count menu bar items of menu bar 1 of (first process whose unix id is $pid)" 2>/dev/null || echo 0)"
  [[ "$count" -gt 0 ]] && { echo "$pid"; exit 0; }
  sleep 0.5
done
echo "App started (PID $pid) but no menu bar items appeared within 15 s. See $state/app.log" >&2
exit 1
