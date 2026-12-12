module webview

$if darwin {
	// capture_bounds reads normal native window geometry.
	pub fn (wv DarwinWebView) capture_bounds() !WindowBounds {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return error('webview: window is closed')
		}
		mut x := i32(0)
		mut y := i32(0)
		mut width := i32(0)
		mut height := i32(0)
		mut position := i32(0)
		if C.vulpi_darwin_bounds_get(wv.handle, &x, &y, &width, &height, &position) != 1 {
			return error('webview: normal window bounds unavailable')
		}
		bounds := WindowBounds{
			x:            int(x)
			y:            int(y)
			width:        int(width)
			height:       int(height)
			has_position: position != 0
		}
		bounds.validate()!
		return bounds
	}

	// restore_bounds applies saved geometry within the desktop work area.
	pub fn (wv DarwinWebView) restore_bounds(bounds WindowBounds) ! {
		assert_main_thread()!
		bounds.validate()!
		if wv.closed || wv.handle == nil {
			return error('webview: window is closed')
		}
		if C.vulpi_darwin_bounds_set(wv.handle, bounds.x, bounds.y, bounds.width, bounds.height,
			if bounds.has_position { 1 } else { 0 }) != 1 {
			return error('webview: native window bounds restoration failed')
		}
	}
}
