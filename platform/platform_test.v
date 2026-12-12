module platform

fn test_detect_is_known_on_this_host() {
	// The test host is Linux, macOS, or Windows in supported CI.
	assert detect() != .unknown
	assert supports(.webview)
}

fn test_supports_on_known_os() {
	for os in [OS.linux, OS.macos, OS.windows] {
		assert supports_on(os, .webview)
		assert supports_on(os, .multi_window)
		assert supports_on(os, .tray) == (os == .linux)
	}
}

fn test_unsupported_capability_on_unknown_os() {
	assert !supports_on(.unknown, .webview)
	assert !supports_on(.unknown, .tray)
	require_on(.unknown, .webview) or {
		assert err.msg().contains('unsupported capability')
		return
	}
	assert false, 'require_on should have failed'
}

fn test_require_on_supported_os() {
	require_on(.linux, .webview)!
	require_on(.macos, .multi_window)!
	require_on(.linux, .tray)!
}

fn test_tray_unimplemented_on_other_desktops() {
	for os in [OS.macos, OS.windows] {
		require_on(os, .tray) or {
			assert err.msg().contains('unsupported capability')
			continue
		}
		assert false, 'tray should be unsupported'
	}
}

fn test_webview_engine_for_each_os() {
	assert webview_engine_for(.linux)! == 'WebKitGTK 4.1'
	assert webview_engine_for(.macos)! == 'WKWebView'
	assert webview_engine_for(.windows)! == 'WebView2'
	webview_engine_for(.unknown) or {
		assert err.msg().contains('no system webview')
		return
	}
	assert false, 'webview_engine_for should have failed'
}
