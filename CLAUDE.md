# t3-usage-bar

Native macOS menu bar app that shows T3 Code's weekly usage per provider. Swift, AppKit and SwiftUI, no dependencies.

## How it works

- Reads `~/.t3/caches/*.json`, which T3 Code writes. Each provider file has `usageLimits.windows[]` (`id`, `label`, `kind`, `usedPercent`, `resetsAt`). Codex also has `usageLimits.resetCredits`.
- One menu bar pill per provider with a weekly limit: a ring around the logo, plus the percent left of its tightest weekly window.
- Clicking any pill opens one black panel listing every provider. Right-click opens Launch at Login and Quit.
- Numbers are percent LEFT, the same as T3 Code's Limits screen. Rings show the fraction left, in each provider's brand colour (taken from T3 Code Bar).
- The design lives in Paper, in the file "T3 Usage Bar". Option B is the one that shipped.

## Commands

- `./build.sh` builds `build/T3 Usage Bar.app` (ad-hoc signed).
- `./build.sh install` also installs to `~/Applications` and relaunches it.
- `.build/release/T3UsageBar --check [dir]` prints what the app parses, from `~/.t3/caches` or a fixture folder.

## Ship

- Remote: `JamesBattyeDev/t3-usage-bar` (private), branch `main`.
- "Ship" means: commit, push `main`, then `./build.sh install`, and confirm with `--check` that the app is running.

## Files

- `Sources/T3UsageBar/Usage.swift`: cache parsing and text formatting.
- `Sources/T3UsageBar/Views.swift`: the pill, ring and panel.
- `Sources/T3UsageBar/main.swift`: status items, the panel window, the right-click menu, and `--check`.
- `Resources/*.svg`: white provider logos, copied from t3code-bar (MIT).
