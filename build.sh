#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app="build/T3 Usage Bar.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/T3UsageBar "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
cp Resources/*.svg "$app/Contents/Resources/"
codesign --force --sign - "$app"
if [[ "${1:-}" == install ]]; then
  pkill -x T3UsageBar && while pgrep -x T3UsageBar >/dev/null; do sleep 0.2; done || true
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/T3 Usage Bar.app"
  cp -R "$app" "$HOME/Applications/"
  open "$HOME/Applications/T3 Usage Bar.app"
  echo "Installed. If the pills don't show, macOS may be filing them under the terminal's app (System Settings > Menu Bar). Quit it and open T3 Usage Bar from Spotlight."
fi
