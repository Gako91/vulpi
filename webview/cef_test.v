module webview

// test_cef_disabled_by_default_and_fails_closed verifies default OS-webview builds
// compile with zero Chromium dependency and fail closed for CEF creation.
fn test_cef_disabled_by_default_and_fails_closed() {
	assert !cef_build_enabled()
	caps := cef_renderer_capabilities(.linux)
	assert caps.kind == .cef
	assert caps.engine_name == 'Chromium Embedded Framework'
	assert !caps.available
	create_cef_backend(Config{}) or {
		assert err is UnsupportedError
		assert err.msg().contains('CEF')
		return
	}
	assert false, 'expected create_cef_backend to fail closed'
}
