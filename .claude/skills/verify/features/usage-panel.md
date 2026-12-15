# Usage panel

A black rounded panel titled "Weekly Limits" with an X button, and one row per provider: ring, name (one line, truncated), subtitle (reset time), a muted line of secondary limits (such as "Fable 72% left"), an optional green reset-credits line, and the percent left with a small "left" label. Rings use the provider's brand colour (the same colours as T3 Code Bar) and show the fraction left. When a provider's reset time has passed, its ring and percent turn grey, the subtitle says "Reset …", and a yellow "Open T3 Code to refresh" line appears.

## Sub-features

- Opens under the clicked pill, with a tail pointing at it (window top y ≈ 30 in `ax.sh windows`).
- If the pill isn't visible in a menu bar strip (overflowed, or the menu bar has slid away in full screen), the tail is hidden and the panel body sits 4 pt from the top of the screen (window y = -6, because the window always keeps the tail's 10 pt so its height never changes). While open, it keeps its x position, and a display link moves it vertically every frame. The pill's own window frame only updates after the menu bar finishes sliding (macOS 26 draws status items in Control Centre), so it reads the live position of the Window Server's menu bar windows (layer `kCGMainMenuWindowLevel`), found off the main thread when the panel opens and when the Space changes. The tail shows as soon as the bar starts to come down.
- Opens with a 0.2 s fade plus a scale from 0.96, anchored at the tail point (top-right when there is no tail), on a strong ease-out. Closing is a 0.15 s fade only, then `orderOut`. Both run on the content view's layer (Core Animation), and a display link calls `invalidateShadow()` while they run so the window shadow follows the shape.
- Clicking a different pill while open does not replay the open. The panel slides to the new x (0.22 s ease-in-out) and the tail moves with it.
- The hosting view is created once per panel and updated through `rootView`, so SwiftUI state survives refreshes. A data change animates the ring fill and the percent (`.numericText`, 0.3 s ease-in-out) and never touches the panel's opacity or scale.
- The X button scales to 0.97 while pressed and brightens on hover (0.15 s).
- Reduced motion (System Settings, Accessibility, Display): fade only. No scale, no slide, no ring or number animation.
- Closes by: the X button, clicking the same pill, or clicking anywhere outside (global mouse monitor). Clicking a different pill re-anchors it.
- Stays open when other providers appear or disappear. If its own provider disappears, it re-anchors to the first pill and keeps its x position.
- Codex row shows `2 resets · expires <day time>` in green.

## How to get to it (user POV)

Left-click any pill. Click X to close.

## Driving it with ax.sh

```bash
S=.claude/skills/verify/scripts
$S/ax.sh open Codex          # prints "<id> <x> <y> 360 <h>"; y ≈ 30 with tail, -6 when flush
$S/shot.sh panel-open        # proof of contents
$S/ax.sh press Codex && $S/ax.sh closed   # same pill toggles it closed
```

Expected capture with `fixtures/mixed`: rows Claude 15% left (orange ring, mostly empty) with "Fable 72% left", Codex 49% left (white ring) with the green resets line, Grok 88% left (grey ring). No Cursor row.

## Gotchas

- The panel isn't in the accessibility tree, so the X button and outside clicks can't be pressed through System Events. Testing them needs a real mouse click, which moves James's cursor. Only do it when he says the machine is free.
- The full-screen menu bar slide can only be tested by entering full screen and moving the mouse away from the top. Same rule: ask first.

## Checking smoothness

`xctrace` needs full Xcode, so the Animation Hitches template is not available with only the command line tools. Instead, measure frame cadence with a temporary patch (do not commit it): in `ShadowTracker.tick`, when an env var such as `T3_FRAME_LOG` is set, append `link.timestamp`, `link.targetTimestamp`, `CACurrentMediaTime()`, the layer's `presentation()?.opacity`, its `transform.m11` and the panel frame to that file. Also call `shadowTracker.follow(...)` for about 0.6 s in `refresh()` so data updates are logged. Launch with the env var set, drive open, same-pill close, re-anchor and a fixture change through `ax.sh`, and write a `# label` line to the log before each step.

For each run of ticks, the gaps between `timestamp` values should all be one refresh interval (16.67 ms at 60 Hz). Any gap over 25 ms is a dropped frame. Also check that `opacity` and `m11` move steadily (open: 0 to 1 and 0.96 to 1; close: 1 to 0; data change: both stay at 1, so the entrance is not replayed).

Last run on the 60 Hz display: open, close, re-anchor slide and data change, 10 to 40 frames each, mean and max gap 16.67 ms, zero gaps over 25 ms, worst callback latency 7 ms (the first open frame).

To see the animation by eye, temporarily multiply the open duration (for example by 10) and take window-only captures with `screencapture -x -l <id>` (keep the shadow by leaving out `-o`). Never loop opens.
