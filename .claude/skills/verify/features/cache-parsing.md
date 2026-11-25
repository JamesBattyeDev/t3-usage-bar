# Cache parsing

Turns `~/.t3/caches/*.json` (or `T3_USAGE_CACHE_DIR`) into provider rows.

## Sub-features

- Only `*.json` files. Temp files like `codex.json.AbC123` are ignored.
- The weekly percent is the highest `usedPercent` among `kind: "weekly"` windows.
- Windows with a missing, non-finite or absurd (≥ 100000) percent are dropped. A bad file never hides the others.
- Secondary limits are shown only if they round above 0. Labels have "Weekly · " stripped.
- Reset credits come from `usageLimits.resetCredits.availableCount` and `nextExpiresAt`.
- Times are local, using the `EEEjmm` template (follows the 12 or 24 hour setting).

## How to get to it (user POV)

Indirect: what the pills and panel show.

## Driving it with ax.sh

```bash
swift build -c release && .build/release/T3UsageBar --check .claude/skills/verify/fixtures/mixed
```

Expected: three lines (Claude 85%, Codex 51% with `2 resets · expires …`, Grok 12%) and no crash. Against real data: `.build/release/T3UsageBar --check`.

## Gotchas

- Reset times are rendered in the machine's time zone, so expected strings differ by locale.
