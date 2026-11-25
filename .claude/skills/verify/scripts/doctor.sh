#!/usr/bin/env bash
# Usage: doctor.sh
# Read-only: is the verify instance up, is it the repo build, which cache dir is it reading, which pills does it show?
set -uo pipefail
root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
pid="$(cat "$root/.verify/pid" 2>/dev/null)" || { echo "FAIL no verify instance (.verify/pid missing). Run launch.sh."; exit 1; }
kill -0 "$pid" 2>/dev/null || { echo "FAIL PID $pid is not running. Run cleanup.sh, then launch.sh."; exit 1; }
cmd="$(ps -o command= -p "$pid")"
[[ "$cmd" == "$root/build/"* ]] && echo "OK   binary: $cmd" || { echo "FAIL PID $pid is not the repo build: $cmd"; exit 1; }
env_dir="$(ps eww -o command= -p "$pid" | tr ' ' '\n' | grep '^T3_USAGE_CACHE_DIR=' | cut -d= -f2-)"
echo "OK   cache dir: ${env_dir:-~/.t3/caches (real data)}"
echo "OK   built from: $(git -C "$root" log -1 --format='%h %s')"
"$(dirname "$0")/ax.sh" pills | sed 's/^/OK   pill: /'
