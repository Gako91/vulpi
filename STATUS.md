# STATUS
Maturity scale: 1 Not started 2 Designed 3 Implemented 4 Unit tested 5 Integration tested 6 Platform verified 7 Security reviewed 8 Documented 9 Released 10 Production validated.

| Area | Level | Evidence |
|---|---|---|
| capabilities/ipc/platform/window/runtime | 4 | v test per module (bin/test) |
| Linux WebKitGTK webview | 6 | unit tests + headless no-display + live create on DISPLAY :1; bridge dispatch live-verified via examples/bridge-probe: granted os.info returned real data, fs.read denied by capability (2026-12-12) |
| macOS webview | 5 | Darwin WKWebView backend implemented (webview_darwin.v + Objective-C shim); macos-15 CI job compiles, links, and passes webview unit tests (run 48927197871). Live GUI bridge dispatch on macOS not yet verified |
| Windows webview | 6 | WebView2 backend (C++ shim, dynamic WebView2Loader.dll); windows-2022 CI compiles/links/unit tests green (run 48927197871) and manual windows-smoke run 48928178604 live-verified bridge dispatch: granted os.info returned real Windows data, fs.read denied by capability. Physical Windows hardware not yet verified; apps must ship WebView2Loader.dll beside the exe |
| plugins/updater/bundler | 4 | v test per module (bin/test); fs/log/osinfo/storage/i18n/http + IPC adapters (fs.read/write/list, log.write, os.info, storage.get/set/delete, i18n.locale, http.get) capability-checked |
| CLI doctor/info/capabilities/build/dev/check | 4 | unit tests + doctor --json run; shipped in release tarballs |
| Create Vlang App template | 5 | cva-templates PRs #132 and #134 merged; scaffold matrix passes; template documents the ~/.vmodules/vulpi link setup (superseded by root-module layout: `v install --git` or link the repo root; CVA pin bump is a follow-up) |
| JS SDK | 4 | vulpi-apps/js, 32 node tests, CI green; typed clients fs/log/os/storage/i18n/http; bridge dispatch live-verified on Linux and Windows |

Releases: v0.1.0–v0.7.0 (Linux CLI tarballs). CI: Linux full test + macOS/Windows webview jobs + cross-platform compile matrix green; Windows runtime smoke (manual) passes.
