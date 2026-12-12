# BLOCKERS

## External Blockers (Require Human / Legal / External Credentials)

1. **Domain & Trademark (`docs/adr/0005-branding-and-domain-gate.md`):**
   `vulpi.dev` is held by a third party ("Vulpine"); Nice 9/42 trademark
   clearance requires legal counsel. Use configurable branding and free GitHub
   Pages hosting (`https://vulpi-apps.github.io/`).
2. **npm Organization & OIDC Trusted Publishers:** `@vulpi-apps/*` npm
   organization setup / OIDC Trusted Publisher bindings on npmjs.com require
   org owner authentication if not creatable via CLI (`npm org ls vulpi-apps`
   currently returns `E404 Scope not found`).
3. **Code-Signing Certificates & Release Key Custody:** Apple Developer ID /
   notarization credentials, Windows Authenticode certificates, Android Play
   keystore, and production Ed25519 updater private keys are external (no paid
   certificates purchased).
4. **Physical macOS / Windows Hardware:** Local workstation runs Linux only;
   native macOS and Windows compile/link/runtime verification relies on
   GitHub-hosted `macos-15` and `windows-2022` CI runners.

## Resolved Historical Internal Notes

- **GUI Live-Display Bridge Verification (Resolved at `v0.13.0`):**
  `examples/bridge-probe` live-verified granted `os.info` dispatch and denied
  `fs.read` across Linux `DISPLAY :1`, `macos-15` (`darwin-smoke`), and
  `windows-2022` (`windows-smoke`).
- **JS SDK (Resolved in `vulpi-apps/js`):** `@vulpi-apps/sdk` is implemented
  and unit-tested (`test/sdk.test.mjs`, `test/plugins.test.mjs`) with typed
  clients (`fs`, `log`, `os`, `storage`, `i18n`, `http`) and
  `Channel`/`createChannel`.
- **Remaining Internal Engineering Work:** Tracked in
  [`vulpi-apps/conformance/competitive-matrix.json`](https://github.com/vulpi-apps/conformance/blob/main/competitive-matrix.json)
  (custom `vulpi://` asset protocol, per-frame origin verification, Wayland
  live smoke, `.deb` install/launch/uninstall smoke, updater HTTPS apply, npm
  CLI packages, and `Create-Node-App` / `Create-Vlang-App` updates).
