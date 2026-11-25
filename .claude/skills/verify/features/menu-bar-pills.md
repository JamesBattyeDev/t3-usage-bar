# Menu bar pills

One black capsule per provider that has a weekly limit. Each has a ring gauge around the provider logo and the highest weekly percent.

## Sub-features

- Order is Claude, Codex, Grok, Antigravity, then the rest. It's enforced with an `autosaveName` per provider (`usage-<id>`, or `verify-usage-<id>` for verify copies) and registered preferred positions, so a ⌘-drag by James persists.
- When the weekly reset time has passed, the ring and percent turn grey until T3 refreshes.
- The number is percent LEFT of the tightest weekly window, the same as T3 Code's Limits screen. The ring is the fraction left, in the provider's brand colour: Claude #D97757, Codex #F4F4F5, Grok #B0B0B0, Antigravity #8C7BD1, others as in T3 Code Bar's `providerStyles`. It turns grey when the reset time has passed.
- Accessibility label: `<Name> <n>% of weekly limit left`.
- Providers with no weekly window, `enabled: false`, or only invalid percents get no pill.

## How to get to it (user POV)

Launch the app. The pills appear in the menu bar to the left of the system icons.

## Driving it with ax.sh

```bash
S=.claude/skills/verify/scripts
$S/launch.sh && $S/ax.sh pills
```

Expected with `fixtures/mixed`: exactly three lines, in this order: `Claude 15% … left`, `Codex 49% … left`, `Grok 88% … left`. Colours are proven by opening the panel and capturing it (the panel rings use the same colours).

## Gotchas

- Pills are images, so their colour can't be read through Accessibility. Prove it from the panel capture.
- With two copies running, the verify copy's pills may be overflowed off the menu bar. Presses still work.
