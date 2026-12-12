# Minimal example

The smallest Vulpi application example. It runs the intended
`vulpi.runtime` lifecycle (init, window, webview, load, show, run,
teardown) against a `MockBackend` that prints each step to stdout, so
it runs headless with no display, window, or real webview.

Note: `vulpi/runtime` is still a skeleton and does not yet export a
`MockBackend`, so this example defines a local `MockBackend` in
`main.v` that mirrors the intended runtime contract. When the runtime
module lands its own mock backend, this example should switch to it.

## Run

```bash
v run examples/minimal/
# or build first:
v examples/minimal/ -o /tmp/vulpi-minimal && /tmp/vulpi-minimal
```

Expected output starts with `[mock] runtime.init` and ends with
`[mock] runtime.shutdown`, followed by a completion summary line.

On this machine, follow the local V resource rule in `AGENTS.md`
(check `pgrep -a -x v`, one V command at a time, `VJOBS=1` under a
2 GiB `systemd-run --user --scope`).
