---
name: verify
description: Drive the real T3 Usage Bar macOS menu bar app (Swift, AppKit) against fixture data and capture proof. Use this after any change to the pills, the usage panel, parsing of ~/.t3/caches, or refresh behaviour, before you call the change done.
---

# Verify T3 Usage Bar

The app is a menu bar–only macOS app (no Dock icon, no main window). A user sees one black pill per provider in the menu bar. Clicking a pill opens a black "Weekly Usage" panel under it. The agent drives it through macOS Accessibility (System Events), and proves it with window-only screen captures and `--check` output.

All helpers live in `.claude/skills/verify/scripts/` and resolve the repo root themselves. Run them from anywhere.

## Isolation and privacy rules

- James usually has the installed copy (`~/Applications/T3 Usage Bar.app`) running. Never kill, restart or reinstall it while verifying. The helpers start a second copy from `build/` and only ever stop the PID they started (stored in `.verify/pid`).
- The verify copy reads fixture data through `T3_USAGE_CACHE_DIR`, never the real `~/.t3/caches`, unless you deliberately launch it against that folder.
- Never capture the full screen. James may be on a video call. `shot.sh` captures only windows owned by the verify PID.
- Every panel open appears on James's real screen. Open it as few times as the proof needs. Never loop or stress-test open and close cycles (for example, leak tests) without asking him first. A perf run doing exactly that made the panel flash for minutes.
- Two copies mean twice the pills, so macOS may push the verify copy's pills off the menu bar. That's expected: they still accept accessibility presses, and the panel then opens flush at the top-right without a tail.

## Launch

```bash
.claude/skills/verify/scripts/launch.sh                       # default fixtures: fixtures/mixed
.claude/skills/verify/scripts/launch.sh path/to/fixture-dir   # any folder of provider JSON files
```

It runs `./build.sh` (release build plus `.app` bundle), starts the binary with `T3_USAGE_CACHE_DIR`, waits until its menu bar items exist (ready means pills are present, up to 15 s), and prints the PID. It refuses to start a second verify copy. The app log is at `.verify/app.log`.

For live-change tests, copy fixtures into a scratch folder first (`.verify/live-fixtures/`) and launch against that, so the checked-in fixtures never change.

## Doctor

```bash
.claude/skills/verify/scripts/doctor.sh
```

Read-only. Checks that the PID is alive, the binary is the repo build (not the installed app), which cache folder it reads, which commit it was built from, and lists the pills. Run this first whenever anything looks off.

## Drive

```bash
S=.claude/skills/verify/scripts
$S/ax.sh pills          # "Claude 15% of weekly limit left" ... left to right
$S/ax.sh open Codex     # ensure the panel is open (presses the pill, retries once); prints its window bounds
$S/ax.sh press Codex    # one raw press: toggles the panel
$S/ax.sh closed         # exit 0 only if no panel window is on screen
$S/ax.sh windows        # "<id> <x> <y> <w> <h>" in top-left screen coords
```

Handles: pills are found by the start of their accessibility label (the provider's display name, such as `Claude`, `Codex`, `Grok` or `Antigravity`). The panel is not in the accessibility tree, so prove its contents with `shot.sh` (which fails if no panel is open). Don't assert on panel height, because it depends on how many lines each row has. Check placement from `ax.sh windows` instead: with the tail, the panel's top `y` sits just under the menu bar (about 25); flush at the top without a tail, `y` is 4. Check the rows themselves from the capture.

`ax.sh open` only ensures that some panel is open. To test re-anchoring to another pill, use `ax.sh press <Other>`.

Parsing without the UI:

```bash
swift build -c release && .build/release/T3UsageBar --check [fixture-dir]
```

This prints one tab-separated line per provider: name, percent left, subtitle, secondary limits, reset credits, staleness. Everything the user sees is percent LEFT (100 minus T3's `usedPercent`), matching T3 Code's Limits screen. Fixture files hold `usedPercent`.

## Evidence

```bash
.claude/skills/verify/scripts/shot.sh <name>   # writes .verify/evidence/<name>-<windowID>.png per window
```

Proof standards:
- Drive the real path: press the pill through Accessibility, then capture the panel window. Don't call internal functions.
- Capture the action and the result: `ax.sh pills` output before and after, plus the panel capture.
- For data changes, change a fixture file the way T3 does (write a temp file, then rename it over the original) and show the pill label changing.
- Measure performance with `ps -o rss=,time= -p $(cat .verify/pid)` over a stated interval. An idle copy should add only hundredths of a second of CPU per minute.

Evidence stays in `.verify/evidence/` (gitignored) after cleanup.

## Cleanup

```bash
.claude/skills/verify/scripts/cleanup.sh
```

Stops only the PID in `.verify/pid`, and only if it's the repo build. Removes the PID file and keeps the evidence. Run it after every failed attempt too. Delete `.verify/live-fixtures/` yourself if you made it.

## Fixtures

`fixtures/mixed/` covers (values as shown, i.e. left): Claude 15% left with Fable 72% left, Codex 49% left with 2 reset credits, Grok 88% left, a disabled Cursor at 99% (hidden), a 1e25 percent (skipped), broken JSON (skipped), and a `grok.json.AbC123` temp file (ignored). Its `checkedAt` is fixed, so every row also shows "T3 last checked …", which is expected.

`fixtures/edge/` covers accuracy and robustness, and its expected `--check` output is:
- Claude 36% left: a string `usedPercent` on a secondary window is dropped, and the weekly limit still shows.
- Codex 67% left: a string `availableCount` drops only the reset-credits line.
- Grok 9% left: the reset time is in the past and the data is stale, so the subtitle is "Reset …", and a yellow line reads "Open T3 Code to refresh · T3 last checked …", with a grey ring and percent.
- Fx 78% left with "1 reset": numeric (malformed) `resetsAt` and `nextExpiresAt` drop only the dates, never the percent or the credit count.
- A very long display name, `enabled: "yes"` (ignored, so it's shown), and a negative used percent clamped, so it shows 100% left.

## Feature map

See `features/README.md`. Cover every entry point a feature lists, not just the convenient one.
