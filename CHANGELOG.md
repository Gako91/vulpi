# Changelog

All notable changes to `vulpi-apps/vulpi` are documented in this file.

## [0.15.0] - 2026-12-12

### Fixed

- **P0 `v run` crash on Linux (`#30`):** Fixed the Linux TCC + Boehm `libgc`
  crash when running WebKitGTK applications via `v run main.v`
  (`webview/boehm_fork_linux.h`, `webview_linux.v`, and menu lifecycle updates),
  plus replaced deprecated `usize` with `uint` for `-prod` builds.
- **IPC Binary, Channel & Window Title Fixes (`#33`):** Preserved `invokeBinary`
  metadata in `fs.write_bytes`, fixed structured `ChannelFrame` JSON payload
  encoding, added `window.set_title` to `plugins/adapters/window_host.v`, and
  expanded adapter/codegen coverage to 81 `CommandSpecs`.

### Added

- **Runtime, Protocol & Multi-Window Parity (`#29`):** Extended
  `runtime.WebviewBackend`, `webview.protocol`, `webview.origin`, and native
  Linux/macOS/Windows webview shims alongside `plugins/adapters/window_host.v`
  and expanded `osinfo` helpers.
- **Dez-Closure Capabilities, Plugins & Confinement (`#31`):**
  - `capabilities.GrantRegistry` (`capabilities/grants.v`) and
    `webview.AssetRegistry` (`asset://` protocol + adversarial isolation tests).
  - Multi-root `plugins.fs` + `BinaryStore` (`vulpi://ipc-bin/`) with atomic
    `0600` writes.
  - Streaming `plugins.http` (`stream`/`cancel`/`download`, multipart, SSRF and
    DNS-rebinding protections).
  - Process confinement (`plugins/confinement`, `ADR-0011`: Linux Landlock +
    Seccomp-BPF, macOS Seatbelt, Windows Job Objects).
  - New official non-reserved plugins (`opener`, `idle`, `paths`), 81-command
    adapter/TS codegen coverage (`plugins/adapters/dez_adapters.v`), bundler
    enhancements, `vulpi migrate` updates, and migration guides
    (`docs/migrations/dez-to-vulpi.md`, `docs/migrations/tauri-to-vulpi.md`).

### Changed

- Bumped root module version (`v.mod`) and single-source CLI version constants
  (`cmd/vulpi/version.v`) from `0.14.0` to `0.15.0`.
- Updated `STATUS.md`, `README.md`, `AGENTS.md`, and `ci.yml` deb-smoke fixture
  for `v0.15.0`.

## [0.14.0] - 2026-12-12

### Added

- Cross-platform `vulpi` CLI release pipeline (`.github/workflows/release.yml`)
  producing live-smoked release archives across Linux (`x86_64` and `arm64`
  glibc + Alpine musl), macOS (`arm64` and `x86_64`), and Windows (`x86_64`),
  with bundled `licenses/LICENSE`, `SHA256SUMS`, CycloneDX 1.5 SBOM
  (`vulpi-v0.14.0-sbom.cdx.json`), and GitHub build provenance attestations.
- Plugin SDK (`plugins.Plugin`, `PluginContext`, `PluginHost`, `ADR-0010` trust
  enforcement) and six official non-reserved plugins (`localhost`, `oauth`,
  `power`, `connectivity`, `printing`, `process_info`) with `CommandSpec`
  TypeScript codegen.
- Expanded `vulpi` CLI subcommands (`run`, `test`, `package`, `lint`, `plugin`,
  `permissions`, `update`, `migrate`, `benchmark`, `clean`, `codegen`, `init`,
  and `fish`/`pwsh` completions) plus SHA-256-verified WebView2 SDK caching.
- Cross-OS bundler formats (AppImage, `.rpm`, `.tar.gz`, `.dmg`, `.pkg`, NSIS,
  WiX MSI, `SHA256SUMS`, CycloneDX/SPDX SBOMs) and signed updater (`ADR-0008`
  Ed25519 verification, HTTPS streaming downloader, staging/atomic swap, and
  crash-recovery rollback markers).
- Mobile (`platform.OS` `.android`/`.ios`, `ADR-0009` JNI/WKWebView transport
  contracts) and opt-in CEF (`ADR-0002` `RendererKind.cef` / `_d_cef.v`
  scaffolding).
- Integrated desktop native capability PRs (`#6`, `#8`, `#12`–`#15`, `#17`–`#24`)
  and `runtime.WebviewBackend` / `vulpi://` custom protocol / per-frame origin
  verification / `Channel` streaming IPC.

### Changed

- Bumped root module version (`v.mod`) and single-source CLI version constants
  (`cmd/vulpi/version.v`) from `0.13.0` to `0.14.0`.
- Updated `STATUS.md` and `README.md` to reflect `v0.14.0` cross-platform CLI
  releases and M2 capabilities.

## [0.13.0] - 2026-12-12

- Added `vulpi bundle --format deb`, `vulpi completion <bash|zsh>`, and
  `vulpi inspect --json`; Linux CLI tarball release.
