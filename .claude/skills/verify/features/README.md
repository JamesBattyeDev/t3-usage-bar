# T3 Usage Bar verification map

This folder is the maintained source for verifying what a user sees and does with T3 Usage Bar. Read the index, then use the matching feature file as the recipe. All commands are in `../scripts/`, and `../SKILL.md` explains launch, doctor and cleanup.

## Baseline preconditions

- Launch a verify copy with `scripts/launch.sh` (default `fixtures/mixed`; `fixtures/edge` for accuracy cases), then run `scripts/doctor.sh`. Require the repo binary and the fixture cache folder.
- Keep panel opens to the minimum the proof needs. James sees every one.
- Never drive the installed copy in `~/Applications`.
- Never capture the full screen. Use `scripts/shot.sh`.

## Driving conventions

- Find pills by the start of their accessibility label (`Claude`, `Codex`, `Grok`, ...).
- Change data the way T3 does: write `<file>.tmp`, then rename it over `<file>.json`, in a copy under `.verify/live-fixtures/`.
- Restore or delete scratch fixtures after mutating them. Keep `.verify/evidence/`.

## Proof and skip reporting

- Pair each action with its result: `ax.sh pills` before and after, and `shot.sh` after opening the panel.
- Record the feature file and entry point with each artifact.
- If a path can't be reached (for example, full-screen menu bar auto-hide while James is using the machine), report what you tried and why it was skipped.

## Features

| Feature | File | Entry points |
|---|---|---|
| Menu bar pills | [menu-bar-pills.md](menu-bar-pills.md) | App launch, data change |
| Usage panel | [usage-panel.md](usage-panel.md) | Left-click a pill, X button, click elsewhere, click the same pill |
| Live refresh | [live-refresh.md](live-refresh.md) | T3 pushes over the websocket; panel open and 5 min refresh; cache file rewrite; 60 s fallback |
| Right-click menu | [right-click-menu.md](right-click-menu.md) | Right-click a pill |
| Cache parsing | [cache-parsing.md](cache-parsing.md) | `--check [dir]`, app launch |
