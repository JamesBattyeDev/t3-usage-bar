#!/usr/bin/env bash
# Usage:
#   ax.sh pills          list each pill's accessibility label, left to right
#   ax.sh press <Name>   left-click the pill whose label starts with <Name> once (toggles the panel)
#   ax.sh open <Name>    make sure the panel is open, anchored to <Name>; fails if it never appears
#   ax.sh closed         succeed only if no panel is on screen
#   ax.sh windows        print "<windowID> <x> <y> <w> <h>" (top-left coords) for each on-screen window the instance owns
set -euo pipefail
root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
pid="$(cat "$root/.verify/pid")"
proc="(first process whose unix id is $pid)"
windows() { swift "$(dirname "$0")/windows.swift" "$pid"; }
press() {
  osascript -e "tell application \"System Events\" to tell $proc to perform action \"AXPress\" of (first menu bar item of menu bar 1 whose description starts with \"$1\")" >/dev/null
  sleep 0.5
}
case "${1:-}" in
  pills)
    osascript -e "tell application \"System Events\" to tell $proc to if (count of menu bars) > 0 then get {description, position} of every menu bar item of menu bar 1" \
      | python3 -I -c '
import sys
raw = sys.stdin.read().strip()
parts = [p.strip() for p in raw.split(",")] if raw else []
n = len(parts) // 3
labels, xs = parts[:n], [int(parts[n + 2 * i]) for i in range(n)]
for x, label in sorted(zip(xs, labels)): print(label)'
    ;;
  press) press "$2" ;;
  open)
    [[ -n "$(windows)" ]] || press "$2"
    [[ -n "$(windows)" ]] || press "$2"
    [[ -n "$(windows)" ]] || { echo "Panel did not open after two presses" >&2; exit 1; }
    windows
    ;;
  closed) [[ -z "$(windows)" ]] || { echo "Panel is still open" >&2; exit 1; } ;;
  windows) windows ;;
  *) sed -n 2,7p "$0"; exit 1 ;;
esac
