# Right-click menu

Right-clicking any pill closes the panel and shows a native menu with "Launch at Login" (a checkmark when enabled, using SMAppService) and "Quit T3 Usage Bar" (⌘Q).

## Sub-features

- Launch at Login toggles registration. Errors show an alert.
- Quit terminates the app.

## How to get to it (user POV)

Right-click (or Control-click) any pill.

## Driving it with ax.sh

There's no accessibility action for a right-click on a status item that reaches the app's `rightMouseUp` branch. Verify Quit on the verify copy by sending it `kill -TERM $(cat .verify/pid)`, which is the same terminate path. A real right-click needs the mouse.

## Gotchas

- Don't toggle Launch at Login on the verify copy. It registers the app bundle at `build/`, which then launches at login instead of the installed copy. If you do it by mistake, toggle it back off.
- The app is ad-hoc signed. If macOS refuses to register it, report the alert text.
