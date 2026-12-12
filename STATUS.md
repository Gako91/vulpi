# STATUS
Maturity scale: 1 Not started 2 Designed 3 Implemented 4 Unit tested 5 Integration tested 6 Platform verified 7 Security reviewed 8 Documented 9 Released 10 Production validated.

| Area | Level | Evidence |
|---|---|---|
| capabilities/ipc/platform/window/runtime | 4 | v test per module (bin/test) |
| Linux WebKitGTK webview | 6 | unit tests + headless no-display + live create on DISPLAY :1 (tiny example, exit 0) |
| macOS/Windows webview | 2 | explicit UnsupportedError |
| plugins/updater/bundler | 4 | v test per module (bin/test) |
| CLI doctor/info/capabilities | 4 | unit tests + doctor --json run |
| Create Vlang App template | 5 | PR Create-Vlang-App/cva-templates#132 merged; scaffold matrix passes |
| JS SDK | 4 | vulpi-apps/js, 7 node tests, CI green; bridge injection pending |
