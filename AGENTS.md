# AGENTS.md — Vulpi

Agent and contributor instructions for the Vulpi core repository.
Vulpi adopts the Vlang Science adopted standards summarized below.

## Project facts

- Language: V (core only — no Rust or Go core).
- License: MIT.
- System webview by default: Linux WebKitGTK 4.1, macOS WKWebView,
  Windows WebView2.
- Security model: deny-by-default capabilities.
- IPC: typed IPC between the web interface and native V code.
- Maturity: Designed / Implemented (skeleton). Not released.

## Adopted standards (Vlang Science)

### Exact pins

- Pin every dependency exactly: V toolchain version, module versions,
  and system libraries. No floating versions, ranges, or `latest`.
- Record the pin where it is consumed (module `v.mod`, CI workflow, or
  build script) and update pins in their own dedicated change.
- Reference local observation (not yet a pin): V 0.5.3,
  gtk+-3.0 3.24.52, webkit2gtk-4.1 2.54.4.

### CI gate

- CI is the gate: a change lands only when CI is green.
- The gate includes, at minimum: build, tests, `v fmt` cleanliness,
  and the documentation check below.
- Do not bypass, skip, or weaken the gate to make a change pass; fix
  the source instead.

### Public documentation completeness

- `missing_public_docs = 0`: every public module, type, function, and
  constant carries a documentation comment. Undocumented public API
  fails the gate.
- Documentation comments start with the identifier they document.

### Identifier-safe names

- Use identifier-safe names only: ASCII letters, digits, and
  underscores; no spaces, hyphens, or punctuation in module, file,
  type, function, or variable identifiers.
- Names must be valid V identifiers and safe to use unquoted in shell
  commands, import paths, and code generation.

## Repository rules

- No `v.mod` at the repository root. Each submodule under `vulpi/`
  owns its `v.mod`, and the manifest `name` matches its import path
  (for example `vulpi.platform` for `vulpi/platform/`).
- Keep the skeleton honest: do not claim implemented behavior in
  README or docs until the code and tests exist.
- Write documentation, commits, and issues in English.
- Never commit secrets; use an `.env.example` template if a secret
  is ever needed.

## Local V resource rule

- Check for other V processes before building: `pgrep -a -x v`.
  Wait if another V process is running; run one V command at a time.
- Run local V builds and tests under a memory cap with a single job:

  ```bash
  systemd-run --user --scope -p MemoryMax=2G -p MemorySwapMax=0 \
    env VJOBS=1 v test ./...
  ```

  On GitHub-hosted CI, run V directly with low `VJOBS`; never use
  `systemd-run` there.
