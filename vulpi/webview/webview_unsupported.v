// Non-Linux backend stub for vulpi.webview.
//
// macOS (WKWebView) and Windows (WebView2) backends are not implemented
// yet, and other platforms have no system webview binding. Every entry
// point returns an explicit UnsupportedError instead of failing to link
// or crashing, so callers get one typed, testable error path.
module webview

$if !linux {
	// create_backend returns UnsupportedError on non-Linux platforms.
	fn create_backend(cfg Config) !WebView {
		_ := cfg
		return unsupported_error($if linux { 'linux' } $else $if darwin { 'darwin' } $else $if windows { 'windows' } $else { 'unknown' })
	}
}
