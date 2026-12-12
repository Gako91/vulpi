# Migrating Desktop Applications (Dez Parity Guide) to Vulpi

This guide summarizes how Vulpi satisfies the non-reserved desktop runtime,
security, plugin, and packaging surface required by `dez`-style desktop apps.

## Completed Core & Plugin Parity (Tracks A, B, D, E, F)

- **Dynamic Grants & `asset://` (Track A + B)**:
  - `capabilities.GrantRegistry` tracks temporary/persistent `read`, `write`,
    `read_write`, and `dir` grants per webview with expiry and revocation.
  - `webview.AssetRegistry` backs `asset://localhost/...` with HTTP `206 Range`
    and >1 GiB streaming reads without full-file buffering.
  - Wired via `grant.check`, `grant.list`, `grant.revoke`, `asset.register`,
    and `asset.revoke`.

- **Multi-Root `fs` & `BinaryStore` (`@vulpi-apps/plugin-fs`)**:
  - Supports named roots (`App`, `AppData`, `AppConfig`, `AppCache`, `AppLog`,
    `Cache`, `Config`, `Data`, `Resource`, `Home`, `Temp`), `fs.move`,
    bounded `fs.tree`, `fs.canonical_path`, `fs.temp_folders`, `fs.export_file`,
    and zero-port `vulpi://ipc-bin/` binary transfers (`fs.read_bytes` /
    `fs.write_bytes`).

- **Streaming HTTP, SSE & Downloads (`@vulpi-apps/plugin-http`)**:
  - `http.request` / `http.request_v2` support Text, Base64, raw bytes,
    multipart uploads, configurable redirects with cross-origin credential
    stripping, SSRF/DNS-rebinding protection, and secret redaction.
  - `http.stream` + `http.cancel` deliver incremental events on `ipc.Channel`.
  - `http.download` streams directly to atomic `0600` files or bounded
    (`<= 64 KiB`) inline Base64 payloads with `content_types` prefix validation.

- **OS Process Confinement (`vulpi.plugins.confinement`)**:
  - Capability probe `confinement.capabilities` + fail-closed enforcement using
    Linux Landlock + Seccomp-BPF + `setpgid`/`killpg` + clamped `setrlimit` +
    `close_range`, macOS Seatbelt SBPL + `FD_CLOEXEC`, and Windows Job Objects.

- **System Plugins & Lifecycle (`opener`, `idle`, `paths`, `runtime`)**:
  - `@vulpi-apps/plugin-opener`, `@vulpi-apps/plugin-idle`, `paths.*`, and
    LIFO runtime shutdown cleanup hooks releasing servers, streams, and grants.

- **Bundler & CLI (`vulpi.bundler`, `cmd/vulpi`)**:
  - Opt-in Linux `bundle_media_framework` (GStreamer plugins + `patchelf` RPATH),
    macOS `Assets.car` + per-arch `external_bins` + custom entitlements + custom
    DMG Finder layout (`dmg_window_width`, `dmg_background`), and SHA-256 +
    byte-size verification of optional `manifest.json` during bundling.

## Remaining Track C Extensions (`@medvednikov` Ownership)

Five reserved native desktop modules remain under `@medvednikov`'s ownership
and should receive additive Track C hooks (see `docs/OWNERSHIP_MATRIX.md`):
`sidecar`, `file_drop`, `menu`, `dialogs`, and `notifications`.
