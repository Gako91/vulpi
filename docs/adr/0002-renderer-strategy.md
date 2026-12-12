# ADR-0002 Renderer strategy

Status: Accepted. Default: OS webview (Linux WebKitGTK 4.1, macOS WKWebView,
Windows WebView2). Managed Chromium/CEF is an optional future backend behind
capability discovery (`platform.RendererKind` / `RendererCapabilities`). Never
claim identical features across engines.
