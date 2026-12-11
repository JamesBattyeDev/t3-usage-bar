# T3 Usage Bar

Native macOS menu bar app that shows T3 Code weekly usage limits per provider.

![T3 Usage Bar menu bar pills and weekly usage panel](docs/preview.jpg)

Each provider with a weekly limit gets a menu bar pill with a ring around the provider icon and the percentage left. Click any pill to open the breakdown panel with reset times, secondary windows, and Codex reset credits. Right-click any pill to check live connection status, toggle **Launch at Login**, or quit.

The app connects live to T3 Code's local server with a read-only token and falls back to `~/.t3/caches/*.json` when T3 Code is not running.

## Requirements

- macOS 14 or later
- T3 Code installed

## Install

### Download a release

1. Download `T3-Usage-Bar.zip` from the [GitHub Releases](https://github.com/JamesBattyeDev/t3-usage-bar/releases/latest) page.
2. Unzip the archive and move `T3 Usage Bar.app` to `/Applications` or `~/Applications`.
3. Because the app is ad-hoc signed and not notarized, clear the quarantine attribute before the first launch:

```bash
xattr -cr "/Applications/T3 Usage Bar.app"
```

4. Open **T3 Usage Bar** from Spotlight or Finder.

If you launch the app from a terminal and the menu bar pills do not appear, quit the app and open **T3 Usage Bar** from Spotlight.

### Build from source

Building from source requires Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/JamesBattyeDev/t3-usage-bar.git
cd t3-usage-bar
./build.sh install
```

`./build.sh install` builds the release binary, copies `T3 Usage Bar.app` to `~/Applications`, and launches it.

## Connect to T3 Code

Without a live token, the app reads cached limits from `~/.t3/caches/*.json`. To enable live updates, open T3 Code once, right-click any pill, and select **Connect to T3 Code**.

That action runs `~/.t3/bin/t3 auth session issue` with the `orchestration:read` scope and saves the token with mode `600` to `~/Library/Application Support/T3 Usage Bar/token`.

## Credits

Provider SVG icons in `Resources/` come from `t3code-bar` under the MIT License.

## License

MIT. See [LICENSE](LICENSE).
