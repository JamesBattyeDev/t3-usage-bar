#!/usr/bin/env bash
# Usage: shot.sh <name>
# Captures ONLY the verify instance's own windows (each pill and the panel), never the rest of the screen.
# Writes .verify/evidence/<name>-<windowID>.png and prints the paths.
set -euo pipefail
root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
out="$root/.verify/evidence"
mkdir -p "$out"
"$(dirname "$0")/ax.sh" windows | while read -r id x y w h; do
  file="$out/$1-$id.png"
  screencapture -x -o -l "$id" "$file"
  echo "$file ($w x $h at $x,$y)"
done
