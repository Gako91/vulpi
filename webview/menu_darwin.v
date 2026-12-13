module webview

$if darwin {
	// set_menu replaces the application menu; an empty tree clears it.
	// Main thread only.
	pub fn (wv DarwinWebView) set_menu(items []MenuItem) ! {
		prepared := prepare_menu_owned(items, true)!
		unsafe {
			if wv.closed || wv.handle == nil || C.vulpi_darwin_is_closed(wv.handle) != 0 {
				return BackendError{
					message: 'webview: set_menu called on a closed webview'
				}
			}
			if C.vulpi_darwin_menu_set(wv.handle, prepared.entries.data, prepared.entries.len) == 0 {
				return BackendError{
					message: 'webview: native menu installation failed'
				}
			}
		}
		store_menu_tree(u64(wv.handle), items)
		_ = prepared.scripts.len
		_ = prepared.strings.len
	}

	// set_accelerator updates the keyboard shortcut of menu item `id`.
	pub fn (wv DarwinWebView) set_accelerator(id string, accel string) ! {
		mut canonical := ''
		if accel.trim_space() != '' {
			canonical = parse_accelerator(accel)!.canonical
		}
		updated := mutate_stored_menu_tree(u64(wv.handle), id, .set_accelerator, canonical,
			false)!
		wv.set_menu(updated)!
	}

	// set_checked updates the checked state of check menu item `id`.
	pub fn (wv DarwinWebView) set_checked(id string, checked bool) ! {
		updated := mutate_stored_menu_tree(u64(wv.handle), id, .set_checked, '', checked)!
		wv.set_menu(updated)!
	}

	// set_enabled updates the enabled state of menu item `id`.
	pub fn (wv DarwinWebView) set_enabled(id string, enabled bool) ! {
		updated := mutate_stored_menu_tree(u64(wv.handle), id, .set_enabled, '', enabled)!
		wv.set_menu(updated)!
	}

	// show_context_menu requests a native popup at the pointer.
	// Main thread only; selections are delivered through menu_action_event.
	pub fn (wv DarwinWebView) show_context_menu(items []MenuItem) ! {
		prepared := prepare_menu_owned(items, false)!
		unsafe {
			if wv.closed || wv.handle == nil || C.vulpi_darwin_is_closed(wv.handle) != 0 {
				return BackendError{
					message: 'webview: show_context_menu called on a closed webview'
				}
			}
			if C.vulpi_darwin_menu_popup(wv.handle, prepared.entries.data, prepared.entries.len) == 0 {
				return BackendError{
					message: 'webview: native context menu failed'
				}
			}
		}
		_ = prepared.scripts.len
		_ = prepared.strings.len
	}
}
