# Live refresh

The app watches the cache folder with a kqueue directory watcher, and only re-parses files whose modified time or size changed. A 60 s fallback timer (30 s tolerance) catches in-place writes and re-attaches the watcher if the folder was missing.

## Sub-features

- Atomic rewrites (temp file plus rename, which is how T3 writes) update pills within about 0.3 s.
- In-place writes update within the fallback interval (up to 90 s).
- Pills are only redrawn when that provider's data changed.
- An open panel re-renders on each refresh, which keeps "Updated … ago" current.

## How to get to it (user POV)

Keep T3 Code running. When it refreshes limits, the pills change on their own.

## Driving it with ax.sh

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
