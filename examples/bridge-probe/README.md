# bridge-probe (GUI, Linux)

Live verification of native bridge dispatch: the page calls
`__vulpi__.invoke('os.info')` (granted) and `fs.read` (denied by
default), then reports both through `probe.done`, which writes
`/tmp/vulpi-bridge-probe.json`.

Run from the repository root on a machine with a display:

```sh
v examples/bridge-probe -o /tmp/bridge-probe
timeout 20 /tmp/bridge-probe   # close the window or let it time out
cat /tmp/vulpi-bridge-probe.json
```

Not part of `bin/test` or CI: it needs a real display.
