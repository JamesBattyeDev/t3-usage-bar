# Cache parsing

Turns `~/.t3/caches/*.json` (or `T3_USAGE_CACHE_DIR`) into provider rows.

## Sub-features

- Only `*.json` files. Temp files like `codex.json.AbC123` are ignored.
- The primary weekly window prefers `kind: "weekly"` windows labelled `"Weekly"` (case-insensitive), falling back to the highest `usedPercent` among all `kind: "weekly"` windows. Model-specific weekly windows (such as Claude's Fable) stay on the secondary line even when tighter.
- Windows with a missing, non-finite, non-numeric or absurd (≥ 100000) percent are dropped one by one. Every field decodes leniently, down to each field inside a window and inside `resetCredits`, so a malformed timestamp only drops that date. One malformed field never hides a valid weekly limit, and a bad file never hides the others.
- Negative percents clamp to 0.
- The re-parse cache key is file identity plus modified time plus size, so an atomic replace with the same size and time is still picked up.
- `checkedAt` is parsed but not shown (James removed the "T3 last checked" line). A reset time in the past shows "Open T3 Code to refresh".
- Secondary limits are shown only if they round above 0. Labels have "Weekly · " stripped.
- Reset credits come from `usageLimits.resetCredits.availableCount` and `nextExpiresAt`.
- Shown values are percent LEFT, the same as T3 Code's Limits screen: `round(100 - clamp(usedPercent, 0, 100))`, half up. The pill and the row show the provider's general `Weekly` window (falling back to the weekly window with the least left). Fixture files hold `usedPercent`.
- Times are local, using the `EEEjmm` template (follows the 12 or 24 hour setting).

## How to get to it (user POV)

Indirect: what the pills and panel show.

## Driving it with ax.sh

```bash
swift build -c release && .build/release/T3UsageBar --check .claude/skills/verify/fixtures/mixed
```

Expected: three lines (Claude 15% left with a "Fable 72% left" column, Codex 49% left with `2 resets · expires …`, Grok 88% left) and no crash. Also run it against `fixtures/edge` and compare with the expectations in `../SKILL.md`. Against real data: `.build/release/T3UsageBar --check`. The columns are: name, percent left, subtitle (reset time), secondary limits, credits, refresh hint.

## Gotchas

- Reset times are rendered in the machine's time zone, so expected strings differ by locale.
