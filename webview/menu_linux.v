module webview

// set_menu replaces the native menu bar; an empty tree clears it.
// Main thread only.
pub fn (wv LinuxWebView) set_menu(items []MenuItem) ! {
	entries := prepare_menu(items, true)!
	if wv.closed || wv.window == nil || (wv.bridge_ctx != unsafe { nil } && wv.bridge_ctx.native_closed) {
		return BackendError{
			message: 'webview: set_menu called on a closed webview'
		}
	}
	unsafe {
		if C.vulpi_gtk_menu_set(wv.window, wv.view, entries.data, entries.len) == 0 {
			return BackendError{
				message: 'webview: native menu installation failed'
			}
		}
	}
}

// show_context_menu requests a native popup at the pointer.
// Main thread only; selections are delivered through menu_action_event.
pub fn (wv LinuxWebView) show_context_menu(items []MenuItem) ! {
	entries := prepare_menu(items, false)!
	if wv.closed || wv.window == nil || (wv.bridge_ctx != unsafe { nil } && wv.bridge_ctx.native_closed) {
		return BackendError{
			message: 'webview: show_context_menu called on a closed webview'
		}
	}
	unsafe {
		if C.vulpi_gtk_menu_popup(wv.window, wv.view, entries.data, entries.len) == 0 {
			return BackendError{
				message: 'webview: native context menu failed'
			}
		}
	}
}
