# Vulpi

> Web technologies. Native power. Built with V.

Vulpi is a cross-platform application framework written in V. It lets you
build desktop applications with web technologies for the interface and V
for native logic, without a Rust or Go core.

## Maturity

| Area | Maturity (1-10 scale in STATUS.md) |
|------|--------|
| Design | 2 Designed |
| Implementation | 3 Implemented, 4 Unit tested (Linux) |
| Release | Not released |

Vulpi is **not released**. There is no stable release, no published
package, and no production-ready guarantee yet. Core modules
(capabilities, ipc, platform, window, runtime, Linux WebKitGTK webview)
and the `vulpi` CLI are implemented with unit tests on Linux.
Windows backend returns an explicit unsupported error; the macOS WKWebView backend is implemented but not yet platform-verified.

## Design principles

- **System webview by default** — no bundled browser engine.
  - Linux: WebKitGTK 4.1
  - macOS: WKWebView
  - Windows: WebView2
- **Deny-by-default capabilities** — an application receives no native
  capability unless it explicitly declares and is granted one.
- **Typed IPC** — communication between the web interface and native V
  code is typed, not ad-hoc string messaging.
- **No Rust or Go core** — the core is V.
- **MIT licensed** — see [LICENSE](LICENSE).

## Local environment (reference)

The skeleton was scaffolded against this local toolchain. These are
observations, not yet exact pins enforced by CI:

- V 0.5.3
- gtk+-3.0 3.24.52
- webkit2gtk-4.1 2.54.4

Exact dependency pins will be recorded per module as implementation lands,
following the standards in [AGENTS.md](AGENTS.md).

## Repository layout

There is intentionally **no `v.mod` at the repository root**. Each
submodule carries its own `v.mod`, following the V `~/.vmodules` layout,
so the directory path is the import path. For example, placing or linking
this repository's `vulpi/` directory under `~/.vmodules/vulpi/` makes
`vulpi.platform` import the code in `vulpi/platform/`.

```text
.
├── cmd/
│   └── vulpi/            # vulpi command entry point (skeleton)
├── docs/
│   └── adr/              # Architecture Decision Records
├── examples/
│   └── minimal/          # Minimal example application (skeleton)
└── vulpi/                # Importable V modules (import path prefix: vulpi.)
    ├── capabilities/     # vulpi.capabilities — deny-by-default capability model
    ├── ipc/              # vulpi.ipc — typed IPC between web UI and V
    ├── platform/         # vulpi.platform — OS platform abstraction
    ├── runtime/          # vulpi.runtime — application runtime and lifecycle
    ├── webview/          # vulpi.webview — system webview bindings
    └── window/           # vulpi.window — native window management
```

Each `vulpi/<name>/` directory contains:

- `v.mod` — module manifest; its `name` matches the import path
  (for example `vulpi.platform`).
- `<name>.v` — module implementation with documented public APIs.
- `<name>_test.v` — unit tests. Run `bin/test` for the full gate.

## Website

There is no `vulpi.dev` site. A project site is TBD; when it exists it
will be hosted on GitHub Pages. Until then, this repository is the
canonical source of information.

## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Vulpi Contributors.
