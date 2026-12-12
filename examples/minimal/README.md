# Minimal example

The smallest Vulpi application example. It drives the real
`vulpi.runtime` lifecycle headless through `runtime.MockBackend`:
`build_app` creates an `App` from an `AppConfig` and registers the
`app.title` command, then `main` runs the app, dispatches
`app.title`, shuts it down, and prints a summary. No display, window,
or real webview is opened.

## Run

```bash
v run examples/minimal/
# or build first:
v examples/minimal/ -o /tmp/vulpi-minimal && /tmp/vulpi-minimal
```

Expected output is a single summary line:

```text
minimal: title="Vulpi Minimal" state=stopped created=1 destroyed=1 (headless, no window opened)
```

On this machine, follow the local V resource rule in `AGENTS.md`
(check `pgrep -a -x v`, one V command at a time, `VJOBS=1` under a
2 GiB `systemd-run --user --scope`).
