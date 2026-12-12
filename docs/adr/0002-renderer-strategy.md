# ADR-0002 Renderer strategy

- **Status:** Accepted
- **Default:** OS webview (Linux WebKitGTK 4.1, macOS WKWebView, Windows WebView2).

## Decision

Default Vulpi builds depend strictly on the host operating system's native
webview engine and carry zero Chromium/CEF build or runtime dependencies.

Optional managed Chromium/CEF support is gated behind:

1. Capability discovery in `vulpi.platform` (`RendererKind.cef` and
   `RendererCapabilities` via `platform.renderer_capabilities_for(os, .cef)`).
2. Conditional compilation pairing `webview/cef_d_cef.v` (`-d cef`) and
   `webview/cef_notd_cef.v` (default builds), exposing `cef_build_enabled()`,
   `cef_renderer_capabilities(os)`, and `create_cef_backend(cfg)`.

Default pure-OS-webview builds compile `webview/cef_notd_cef.v`, where
`cef_build_enabled()` returns `false` and `create_cef_backend` fails closed
with `UnsupportedError`. Even with `-d cef`, CEF creation fails closed until an
external CEF runtime distribution is integrated. Never claim identical
features across engines.
