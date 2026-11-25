# Usage panel

A black rounded panel titled "Weekly Usage" with an "Updated … ago" label, an X button, and one row per provider: ring, name, subtitle (reset time and any non-zero secondary limits), an optional green reset-credits line, and the percent.

## Sub-features

- Opens under the clicked pill, with a tail pointing at it (height 245).
- If the pill isn't visible in a menu bar strip (overflowed, or the menu bar has slid away in full screen), there's no tail (height 235) and the panel sits flush at the top of the screen. While open, it keeps its x position and only slides vertically (0.22 s ease-out).
- Closes by: the X button, clicking the same pill, or clicking anywhere outside (global mouse monitor). Clicking a different pill re-anchors it.
- Codex row shows `2 resets · expires <day time>` in green.

## How to get to it (user POV)

Left-click any pill. Click X to close.

## Driving it with ax.sh

```bash
S=.claude/skills/verify/scripts
$S/ax.sh open Codex          # prints "<id> <x> <y> 360 245" (or 235 without tail)
$S/shot.sh panel-open        # proof of contents
$S/ax.sh press Codex && $S/ax.sh closed   # same pill toggles it closed
```

Expected capture with `fixtures/mixed`: rows Claude 85% (red ring) with "Fable 28%", Codex 51% (yellow) with the green resets line, Grok 12% (green). No Cursor row.

## Gotchas

- The panel isn't in the accessibility tree, so the X button and outside clicks can't be pressed through System Events. Testing them needs a real mouse click, which moves James's cursor. Only do it when he says the machine is free.
- The full-screen menu bar slide can only be tested by entering full screen and moving the mouse away from the top. Same rule: ask first.
