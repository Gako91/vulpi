module webview

// capture_bounds reads normal native window geometry.
pub fn (wv LinuxWebView) capture_bounds() !WindowBounds {
	assert_main_thread()!
	if wv.closed || wv.window == nil || !bounds_window_live(wv.view_id) {
		return error('webview: window is closed')
	}
	mut x := i32(0)
	mut y := i32(0)
	mut width := i32(0)
	mut height := i32(0)
	mut position := i32(0)
	if C.vulpi_gtk_bounds_get(wv.window, &x, &y, &width, &height, &position) != 1 {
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
pub fn (wv LinuxWebView) restore_bounds(bounds WindowBounds) ! {
	assert_main_thread()!
	bounds.validate()!
	if wv.closed || wv.window == nil || !bounds_window_live(wv.view_id) {
		return error('webview: window is closed')
	}
	if C.vulpi_gtk_bounds_set(wv.window, bounds.x, bounds.y, bounds.width, bounds.height,
		if bounds.has_position { 1 } else { 0 }) != 1 {
		return error('webview: native window bounds restoration failed')
	}
}

// The window-manager registry drops a view before GTK destroys it.
fn bounds_window_live(id u64) bool {
	mut mgr := unsafe { g_window_manager }
	mgr.mu.lock()
	defer { mgr.mu.unlock() }
	return id in mgr.open_windows
}
