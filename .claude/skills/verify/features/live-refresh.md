# Live refresh

The installed app gets its numbers live from T3 Code's local server. It reads the port from `~/.t3/userdata/server-runtime.json`, swaps a read-only key (`~/Library/Application Support/T3 Usage Bar/token`, mode 600) for a websocket ticket, and subscribes to `subscribeServerConfig`. Provider updates arrive as pushed chunks. It also sends `server.refreshProviders` when it connects, when the panel opens (at most once a minute) and every 5 minutes, which makes T3 re-check every provider's limits. Disconnects retry with backoff up to 60 s. With no key or a rejected key it keeps checking every 60 s, so a key from `--connect` is picked up. A socket that goes 45 s without any frame (pings run every 15 s) is dropped and reconnected.

Copies started with `T3_USAGE_CACHE_DIR` (every verify copy) never go live. They read only the fixture folder.

When live data isn't available (no key, key rejected, T3 not running), the app reads the cache folder instead. That fallback watches the cache folder with a kqueue directory watcher, and only re-parses files whose modified time or size changed. A 60 s fallback timer (30 s tolerance) catches in-place writes and re-attaches the watcher if the folder was missing.

## Sub-features

- Atomic rewrites (temp file plus rename, which is how T3 writes) update pills within about 0.3 s.
- In-place writes update within the fallback interval (up to 90 s).
- Pills are only redrawn when that provider's data changed.
- An open panel re-renders on each refresh, which keeps "Updated … ago" current.

## How to get to it (user POV)

Keep T3 Code running. The pills change on their own. Right-click a pill: the first menu line says "Live from T3 Code", "Waiting for T3 Code", or offers "Connect to T3 Code" when there's no working key.

## Driving the live path

```bash
swift build -c release && .build/release/T3UsageBar --live
```

Read-only against the real T3. It prints the pushed snapshot with each provider's "checked N s ago", sends one `server.refreshProviders`, and prints the provider list from that request's reply. It exits 1 if the refresh fails or doesn't answer within 90 s, and 2 if `T3_USAGE_CACHE_DIR` is set. Proof of freshness: every "checked" age after the refresh is a few seconds. Measured on 2026-11-25: all four providers went from 60 to 296 s to 1 to 2 s, in about 2 s. `--connect` issues a new key through `~/.t3/bin/t3 auth session issue --scope orchestration:read`. Don't run it unless the key is missing or rejected, because each run adds a session in T3's Authorized clients.

## Driving the cache fallback with ax.sh

```bash
S=.claude/skills/verify/scripts
L=.verify/live-fixtures; mkdir -p $L && cp .claude/skills/verify/fixtures/mixed/*.json $L/
$S/launch.sh $L && $S/ax.sh pills | grep Grok          # Grok 88% of weekly limit left (fixture usedPercent 12)
python3 -I -c 'import json,os,sys; p=sys.argv[1]; d=json.load(open(p)); d["usageLimits"]["windows"][0]["usedPercent"]=73; open(p+".tmp","w").write(json.dumps(d)); os.rename(p+".tmp",p)' $L/grok.json
sleep 1; $S/ax.sh pills | grep Grok                    # Grok 27% … left (usedPercent 73)
```

Idle cost of the fallback: `ps -o rss=,time= -p $(cat .verify/pid)`, then again 90 s later. Measured on 2026-11-25: +0.02 s CPU per 90 s, about 39 MB RSS.

## Measuring live-mode cost

Never attach tools to the installed app or launch a second GUI copy. Measure the live path headlessly:

```bash
swift build -c release && .build/release/T3UsageBar --live --stay 400
```

`--stay N` runs the same `LiveConnection` as the app for N seconds with no UI. On every change it draws every pill with `pillImage`, the app's own renderer, and prints the time, the percents and "drew N pills". The app only redraws a pill when its percent, name or reset state changes, so this is the worst case. Run it from a copy of the binary inside a built `.app` so the SVG logos load like in the app.

Sample it from outside, every second, for at least 5 minutes (T3 pushes about three 0.5 MB `providerStatuses` frames a minute):

```bash
footprint <pid> | grep Footprint:          # current physical footprint
vmmap --summary <pid> | grep -i footprint  # current and peak, take it just before exit
ps -o time= -p <pid>                       # CPU; compare 60 s in with the end, so connect cost is left out
```

Read-only checks on the installed app are fine: `footprint`, `vmmap --summary` and `ps` on its PID.

Measured on 2026-11-26, 400 s runs against the real T3, all at the same time:

| Run | Footprint steady (median) | Footprint peak | CPU per minute |
|---|---|---|---|
| Installed app, before (GUI, 17 h up) | 41 to 50 MB | 174 MB sampled, 230 MB lifetime | 0.15 s |
| `--stay`, before (Metal `ImageRenderer`) | 23 MB | 159 MB | 0.056 s |
| `--stay`, after (CPU `pillImage`) | 15 MB | 22 MB | 0.036 s |
| `--stay`, after, no pill drawing | 11 MB | 16 MB | 0.020 s |
| Bare socket that only receives T3's frames | 9 MB | 9 MB | 0.011 s |

The spikes came from `ImageRenderer.nsImage`. It renders through Metal: the first render in a process adds about 120 MB of "owned unmapped (graphics)" memory and about 80 ms of CPU. The app tore that down after each render and paid it again on the next one. It redrew every pill on each push, because `checkedAt` changes even when nothing visible does. `pillImage` draws the same SwiftUI `Pill` into a CPU bitmap (`ImageRenderer.render` into a `CGContext`), which costs about 2 ms and no GPU memory. JSON decoding was never the problem: one 0.5 MB frame decodes in about 0.6 ms and under 2 MB.

The installed app after that fix (main at b0a5835, GUI, 360 s): footprint 17 to 24 MB, peak 26 MB, 0.043 s CPU a minute.

### Socket: URLSession to Network.framework

`URLSessionWebSocketTask` turned every 0.5 MB text frame into a `String` (UTF-8 to UTF-16, `__CFFromUTF8`), and the app turned it back with `Data(text.utf8)` (`__CFToUTF8`). Those two were the top on-CPU frames in `sample` on the installed app. The socket is now an `NWConnection` with `NWProtocolWebSocket`, which hands each message over as `Data`. Frames are decoded on the socket's own queue, and the main thread is only woken when the provider list changes, a refresh reply arrives, or a 5-minute refresh is due.

Measured on 2026-11-26, 400 s, all runs at the same time within each pair of rows:

| Run | Footprint steady (median) | Footprint peak | CPU per minute |
|---|---|---|---|
| `--stay`, URLSession (main at b0a5835) | 15 MB | 22.5 MB | 0.029 s |
| `--stay`, NWConnection | 13 MB | 19.6 MB | 0.016 s |
| `--stay`, NWConnection, no pill drawing | 8 MB | 13.5 MB | 0.011 s |
| Bare URLSession socket that only receives | 5.6 MB | 9 MB | 0.0125 s |
| Bare NWConnection socket that only receives | 4.9 MB | 7.8 MB | 0.0054 s |

`ps` counts CPU in 10 ms steps, so each figure is plus or minus 0.002 s a minute. `--stay` draws every pill on every change (14 times in these runs). The app only redraws when a percent changes, so the no-drawing row is the app's live cost.

What is left in the live path, from `sample` on a headless no-drawing run: about half is Network.framework reading and unframing the websocket, including its mandatory UTF-8 check (`nw_framer_*`, `nw_ws_parse_input`, `nw_utf8_validator_parse`). That is the bare NWConnection row, and it can't be cut while subscribed. The other half is the JSON scan of each 0.5 MB frame in `Socket.handle` (about 0.6 ms each, about 0.002 s a minute) plus dispatch. The AppKit shell on its own cost about 0.013 s a minute in the cache-only app (2026-11-25), so the whole app cannot get under 0.01 s a minute from the socket alone.

Then (2026-11-26): the subscription and refresh ask for `providerCatalogsOnDemand` and `workspaceSnapshotsOnDemand`, which shrinks each push from 515 KB to about 159 KB with the same usage data. The cache watcher is off while live data flows. `checkedAt` no longer counts as a change, so a push that only bumps check times doesn't wake the main thread.

| Run (installed GUI app unless noted, 6 min) | Footprint | Peak | CPU per minute |
|---|---|---|---|
| Installed app, final | 16 to 17 MB | 19.8 MB | 0.025 to 0.035 s |
| Bare `NSStatusItem` app with one title, same machine | n/a | n/a | 0.005 s |
| Verify copy on static fixtures (no live data) | n/a | n/a | 0.02 s |

T3 pushes vary with how busy it is (about 3 to 6 a minute while agents run), so compare runs side by side, not across sessions.

## Gotchas

- An in-place write (`open(p,'w')`) won't show for up to 90 s. That's expected, not a failure.
- Deleting and recreating the folder drops the watcher until the next fallback tick.
