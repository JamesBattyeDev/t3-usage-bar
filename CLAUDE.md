# t3-usage-bar

Native macOS menu bar app that shows T3 Code's weekly usage per provider. Swift, AppKit and SwiftUI, no dependencies.

## How it works

- Live first: connects to T3 Code's local server (port from `~/.t3/userdata/server-runtime.json`) with a read-only key in `~/Library/Application Support/T3 Usage Bar/token`, subscribes to its config stream, and calls `server.refreshProviders` on connect, on panel open (max once a minute) and every 5 minutes. See `Sources/T3UsageBar/Live.swift`.
- Fallback, and all verify copies: reads `~/.t3/caches/*.json`, which T3 Code writes. Each provider file has `usageLimits.windows[]` (`id`, `label`, `kind`, `usedPercent`, `resetsAt`). Codex also has `usageLimits.resetCredits`.
- One menu bar pill per provider with a weekly limit: a ring around the logo, plus the percent left of its general `Weekly` window (or tightest weekly window if none is labelled `Weekly`).
- Clicking any pill opens one black panel listing every provider. Right-click opens the live status line (or Connect to T3 Code), Launch at Login and Quit.
- Numbers are percent LEFT, the same as T3 Code's Limits screen. Rings show the fraction left, in each provider's brand colour (taken from T3 Code Bar).
- The design lives in Paper, in the file "T3 Usage Bar". Option B is the one that shipped.

## Commands

- `./build.sh` builds `build/T3 Usage Bar.app` (ad-hoc signed).
- `./build.sh install` also installs to `~/Applications` and relaunches it.
- `./build.sh release` builds a universal (`arm64` + `x86_64`) app and archives `build/T3-Usage-Bar.zip`.
- `.build/release/T3UsageBar --check [dir]` prints what the app parses, from `~/.t3/caches` or a fixture folder.
- `.build/release/T3UsageBar --live` prints the live snapshot, forces one refresh and prints again, with each provider's last-checked age.
- `.build/release/T3UsageBar --live --stay 400` runs the live connection headless for 400 s and draws the pills on every change, for measuring memory and CPU from outside. See `.claude/skills/verify/features/live-refresh.md`.
- `.build/release/T3UsageBar --connect` issues a new read-only key via `~/.t3/bin/t3 auth session issue`. Only when the key is missing or revoked; each run adds a session in T3.

## Ship

- Remote: `JamesBattyeDev/t3-usage-bar` (public), branch `main`.
- "Ship" means: commit, push `main`, then `./build.sh install`, and confirm with `--check` that the app is running.

## Files

- `Sources/T3UsageBar/Usage.swift`: cache parsing and text formatting.
- `Sources/T3UsageBar/Live.swift`: the live connection to T3 Code and key issuing.
- `Sources/T3UsageBar/Views.swift`: the pill, ring and panel.
- `Sources/T3UsageBar/main.swift`: status items, the panel window, the right-click menu, and `--check`.
- `Resources/*.svg`: white provider logos, copied from t3code-bar (MIT).
