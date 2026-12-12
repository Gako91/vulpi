// Optional managed Chromium/CEF renderer scaffolding enabled only with `-d cef`.
// Default pure-OS-webview builds compile `webview/cef_notd_cef.v` instead.
module webview

import vulpi.platform

// cef_build_enabled reports whether the binary was compiled with `-d cef`.
pub fn cef_build_enabled() bool {
	return true
}

// cef_renderer_capabilities returns discovered CEF renderer capabilities for `os`.
// Note: `-d cef` currently provides compile-time opt-in scaffolding only and
// fails closed until a native CEF runtime library is integrated.
pub fn cef_renderer_capabilities(os platform.OS) platform.RendererCapabilities {
	return platform.renderer_capabilities_for(os, .cef)
}

// create_cef_backend attempts to construct an optional CEF WebView backend.
// Currently fails closed with `UnsupportedError` because no CEF C/C++ runtime
// binaries are bundled in Vulpi.
pub fn create_cef_backend(cfg Config) !WebView {
	cfg.validate()!
	return UnsupportedError{
		message: 'webview: CEF backend (-d cef) runtime library is not bundled yet; use system webview'
	}
}
