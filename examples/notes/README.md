# Notes example

A small notes application example. It registers two typed runtime
commands through the real `vulpi.runtime`: `notes.save` (payload is
the note text, result is `ok`) and `notes.list` (payload is ignored,
result is the saved notes joined by `\n`). Both handlers are backed
by a shared in-memory `NotesStore` and first check a
`vulpi.capabilities.PermissionSet` for their command, the `main`
window, and the `file://` origin, mirroring the deny-by-default
`require_capability` pattern in `vulpi.plugins.adapters`. Only those
two commands are granted in `build_app`. The store is not
persistent: notes are lost when the process exits.

By default `main.v` runs headless through `runtime.MockBackend`: it
creates the app, saves two fixed notes, dispatches `notes.list`,
shuts down, and prints a deterministic summary. No display, window,
or real webview is opened.

`index.html` is a plain frontend for a live webview host: it uses
the bridge invoke pattern (`window.__vulpi__.invoke('notes.save',
...)` and `window.__vulpi__.invoke('notes.list', '')`), the same
shape as `examples/bridge-probe/page.html`. The headless `main.v`
does not load it.

## Run

```bash
v run examples/notes/
# or build first:
v examples/notes/ -o /tmp/vulpi-notes && /tmp/vulpi-notes
```

Expected output is a single summary line:

```text
notes: count=2 notes="First note|Second note" state=stopped created=1 destroyed=1 (headless, no window opened)
```

On this machine, follow the local V resource rule in `AGENTS.md`
(check `pgrep -a -x v`, one V command at a time, `VJOBS=1` under a
2 GiB `systemd-run --user --scope`).

## Verified and not verified

Verified (headless, level 4 — unit tested only where the runtime and
capability modules already carry tests; this example adds no new
maturity claim): the real `vulpi.runtime` lifecycle and command
dispatch run on `MockBackend`, `notes.save` appends to the
in-memory store, `notes.list` returns the saved notes in order, and
the capability check runs before each handler touches the store.

Not verified: any live GUI. `index.html` is not loaded by the
headless run, no real webview window, native bridge transport, or
display was exercised, and no persistence, sync, or production
security property is claimed for the in-memory store or the
attach-time `file://` origin.
