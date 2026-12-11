#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/T3 Usage Bar.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ "${1:-}" == release ]]; then
  swift build -c release --triple arm64-apple-macosx14.0
  swift build -c release --triple x86_64-apple-macosx14.0
  lipo -create \
    .build/arm64-apple-macosx/release/T3UsageBar \
    .build/x86_64-apple-macosx/release/T3UsageBar \
    -output "$app/Contents/MacOS/T3UsageBar"
else
  swift build -c release
  cp .build/release/T3UsageBar "$app/Contents/MacOS/"
fi
cp Info.plist "$app/Contents/"
cp Resources/*.svg "$app/Contents/Resources/"
codesign --force --sign - "$app"
if [[ "${1:-}" == release ]]; then
  rm -f build/T3-Usage-Bar.zip
  ditto -c -k --keepParent "$app" build/T3-Usage-Bar.zip
  echo "Built build/T3-Usage-Bar.zip"
elif [[ "${1:-}" == install ]]; then
  pkill -x T3UsageBar && while pgrep -x T3UsageBar >/dev/null; do sleep 0.2; done || true
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/T3 Usage Bar.app"
  cp -R "$app" "$HOME/Applications/"
  open "$HOME/Applications/T3 Usage Bar.app"
  echo "Installed. If the pills don't show, macOS may be filing them under the terminal's app (System Settings > Menu Bar). Quit it and open T3 Usage Bar from Spotlight."
fi
