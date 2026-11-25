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

Idle cost: `ps -o rss=,time= -p $(cat .verify/pid)`, then again 90 s later. Measured on 2026-11-25: +0.02 s CPU per 90 s, about 39 MB RSS.

## Gotchas

- An in-place write (`open(p,'w')`) won't show for up to 90 s. That's expected, not a failure.
- Deleting and recreating the folder drops the watcher until the next fallback tick.
