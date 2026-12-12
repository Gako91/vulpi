# STATUS
Maturity scale: 1 Not started 2 Designed 3 Implemented 4 Unit tested 5 Integration tested 6 Platform verified 7 Security reviewed 8 Documented 9 Released 10 Production validated.

| Area | Level | Evidence |
|---|---|---|
| capabilities/ipc/platform/window/runtime | 4 | v test per module (bin/test) |
| Linux WebKitGTK webview | 6 | unit tests + headless no-display + live create on DISPLAY :1; bridge dispatch live-verified via examples/bridge-probe: granted os.info returned real data, fs.read denied by capability (2026-12-12) |
| macOS webview | 6 | Darwin WKWebView backend; macos-15 CI compiles/links/unit-tests and the manual darwin runtime smoke live-verified bridge dispatch (run 48929252294: granted command returned real data, ungranted denied) |
| Windows webview | 6 | WebView2 backend (C++ shim, dynamic WebView2Loader.dll); windows-2022 CI compiles/links/unit tests green (run 48927197871) and manual windows-smoke run 48928178604 live-verified bridge dispatch: granted os.info returned real Windows data, fs.read denied by capability. Physical Windows hardware not yet verified; apps must ship WebView2Loader.dll beside the exe |
| plugins/updater/bundler | 4 | v test per module (bin/test); fs/log/osinfo/storage/i18n/http + IPC adapters capability-checked; bundler materializes a Linux bundle (binary + desktop entry + icon) from a validated config, plus Windows/macOS bundle plans and materializers and DEB staging (control + layout only, no built .deb) at level 4; signed updater Ed25519 verification implemented in ADR 0008 at level 4 (unit tested: RFC 8032 known-answer, sign/verify round trip, tamper/unknown-key/wrong-channel/downgrade rejection); signing custody and release signing step still external, not in this repo |
| Module layout | 5 | Root v.mod `vulpi`; modules at repo root; `v install --git` + scratch consumer verified locally and in PR #1 verification |
| CLI doctor/info/capabilities/build/dev/check/bundle | 4 | unit tests + doctor --json run; shipped in release tarballs |
| Mobile (Android/iOS) | 2 | ADR 0009 designed only: V 0.5.3 emits C for `-os android`/`-os ios` but linking fails on this host (no NDK/SDK/Xcode); no backend code, APK/AAB/IPA, or device verification |
| Create Vlang App template | 5 | cva-templates PRs #132, #134, #135 merged; template pins Vulpi v0.8.0 in v.mod and drives the real vulpi.runtime (MockBackend headless); scaffold matrix incl. template-vulpi cell passes |
| JS SDK | 4 | vulpi-apps/js, 36 node tests, CI green; typed clients fs/log/os/storage/i18n/http plus Channel/createChannel; bridge dispatch live-verified on Linux and Windows |

Releases: v0.1.0–v0.10.0 (Linux CLI tarballs). v0.10.0: bundler adds Windows bundle plan/materializer (optional WebView2 loader), macOS .app bundle plan/Info.plist/materializer, and Debian staging (control + layout only, no built .deb), all level 4; signed updater designed in ADR 0008 (level 2, not implemented at v0.10.0). v0.9.0: `vulpi bundle` CLI command (plan with `--json`, materializes to `target/bundle/`) and the minimal example drives the real `vulpi.runtime`. v0.8.0: installable root-module layout (`v install --git https://github.com/vulpi-apps/vulpi`, imports `vulpi.*`) and bundler materializer. CI: Linux full test + macOS/Windows webview jobs + cross-platform compile matrix green; Windows and Darwin runtime smokes (manual) pass.
