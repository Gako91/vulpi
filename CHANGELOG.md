# Changelog

All notable changes to `vulpi-apps/vulpi` are documented in this file.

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
