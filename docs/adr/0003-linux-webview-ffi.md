# ADR-0003 Linux webview FFI

Status: Accepted. Manual C decls in `.c.v`, `#pkgconfig` guarded, main-thread
only, UTF-8 `.str`, V owns handles, headless returns `NoDisplayError`. See
`vulpi/webview/webview_linux.c.v`.
