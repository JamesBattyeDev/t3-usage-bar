#!/usr/bin/env bash
# Usage: shot.sh <name>
# Captures ONLY the verify instance's own windows (each pill and the panel), never the rest of the screen.
# Writes .verify/evidence/<name>-<windowID>.png and prints the paths.
set -euo pipefail
root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
out="$root/.verify/evidence"
mkdir -p "$out"
captured=0
while read -r id x y w h; do
  file="$out/$1-$id.png"
  screencapture -x -o -l "$id" "$file"
  echo "$file ($w x $h at $x,$y)"
  captured=1
done < <("$(dirname "$0")/ax.sh" windows)
[[ "$captured" == 1 ]] || { echo "No window to capture: the panel is not open." >&2; exit 1; }
