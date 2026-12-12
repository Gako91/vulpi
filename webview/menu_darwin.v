module webview

$if darwin {
	// set_menu replaces the application menu; an empty tree clears it.
	// Main thread only.
	pub fn (wv DarwinWebView) set_menu(items []MenuItem) ! {
		entries := prepare_menu(items, true)!
		unsafe {
			if wv.closed || wv.handle == nil || C.vulpi_darwin_is_closed(wv.handle) != 0 {
				return BackendError{
					message: 'webview: set_menu called on a closed webview'
				}
			}
			if C.vulpi_darwin_menu_set(wv.handle, entries.data, entries.len) == 0 {
				return BackendError{
					message: 'webview: native menu installation failed'
				}
			}
		}
	}

	// show_context_menu requests a native popup at the pointer.
	// Main thread only; selections are delivered through menu_action_event.
	pub fn (wv DarwinWebView) show_context_menu(items []MenuItem) ! {
		entries := prepare_menu(items, false)!
		unsafe {
			if wv.closed || wv.handle == nil || C.vulpi_darwin_is_closed(wv.handle) != 0 {
				return BackendError{
					message: 'webview: show_context_menu called on a closed webview'
				}
			}
			if C.vulpi_darwin_menu_popup(wv.handle, entries.data, entries.len) == 0 {
				return BackendError{
					message: 'webview: native context menu failed'
				}
			}
		}
	}
}
