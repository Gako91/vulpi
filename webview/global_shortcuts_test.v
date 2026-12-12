module webview

fn test_shortcut_accepts_supported_combinations() {
	for key in ['A', '0', 'F1', 'F11'] {
		ShortcutOptions{
			id:          'show_window'
			description: 'Show window'
			key:         key
			ctrl:        true
		}.validate()!
	}
}

fn test_shortcut_modifier_mask() {
	opts := ShortcutOptions{
		ctrl:  true
		alt:   true
		shift: true
		meta:  true
	}
	assert opts.modifier_mask() == 15
}

fn test_shortcut_rejects_unmodified_key() {
	ShortcutOptions{
		id:          'show_window'
		description: 'Show window'
		key:         'A'
	}.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_shortcut_rejects_invalid_key() {
	for key in ['a', '', 'F12', 'A+B', 'Enter'] {
		ShortcutOptions{
			id:          'show_window'
			description: 'Show window'
			key:         key
			ctrl:        true
		}.validate() or {
			assert err is InvalidConfigError
			continue
		}
		assert false
	}
}

fn test_shortcut_rejects_invalid_id() {
	ShortcutOptions{
		id:          'invalid id'
		description: 'Show window'
		key:         'A'
		ctrl:        true
	}.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_shortcut_closed_handle_is_idempotent() {
	mut shortcut := GlobalShortcut{}
	shortcut.close()
	shortcut.close()
	shortcut.state() or {
		assert err is BackendError
		return
	}
	assert false
}
