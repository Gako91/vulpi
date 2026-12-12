// Default pure-OS-webview stub paired with `webview/cef_d_cef.v`.
// Ensures standard Vulpi builds have zero Chromium/CEF build or runtime dependencies.
module webview

import vulpi.platform

// cef_build_enabled reports whether the binary was compiled with `-d cef`.
pub fn cef_build_enabled() bool {
	return false
}

// cef_renderer_capabilities returns discovered CEF renderer capabilities for `os`.
pub fn cef_renderer_capabilities(os platform.OS) platform.RendererCapabilities {
	return platform.renderer_capabilities_for(os, .cef)
}

// create_cef_backend fails closed with `UnsupportedError` when built without `-d cef`.
pub fn create_cef_backend(cfg Config) !WebView {
	_ := cfg
	return UnsupportedError{
		message: 'webview: CEF backend disabled in default OS-webview build (recompile with -d cef when CEF runtime is available)'
	}
}
