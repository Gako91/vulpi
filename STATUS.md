# STATUS
Maturity scale: 1 Not started 2 Designed 3 Implemented 4 Unit tested 5 Integration tested 6 Platform verified 7 Security reviewed 8 Documented 9 Released 10 Production validated.

| Area | Level | Evidence |
|---|---|---|
| capabilities/ipc/platform/window/runtime | 4 | v test per module (bin/test) |
| Linux WebKitGTK webview | 6 | unit tests + headless no-display + live create on DISPLAY :1; bridge dispatch live-verified via examples/bridge-probe: granted os.info returned real data, fs.read denied by capability (2026-12-12) |
| macOS webview | 5 | Darwin WKWebView backend implemented (webview_darwin.v + Objective-C shim); macos-15 CI job compiles, links, and passes webview unit tests (run 48925302129). Live GUI bridge dispatch on macOS not yet verified |
| Windows webview | 2 | explicit UnsupportedError |
| plugins/updater/bundler | 4 | v test per module (bin/test); fs/log/osinfo/storage/i18n/http + IPC adapters (fs.read/write/list, log.write, os.info, storage.get/set/delete, i18n.locale, http.get) capability-checked |
| CLI doctor/info/capabilities/build/dev/check | 4 | unit tests + doctor --json run; shipped in v0.2.0 tarball |
| Create Vlang App template | 5 | PR Create-Vlang-App/cva-templates#132 merged; scaffold matrix passes |
| JS SDK | 4 | vulpi-apps/js, 7 node tests, CI green; bridge injected + native dispatch live-verified on Linux |

Releases: v0.1.0–v0.5.0 (Linux CLI tarballs). CI: Linux full test + macOS webview test + macOS/Windows compile matrix green.
