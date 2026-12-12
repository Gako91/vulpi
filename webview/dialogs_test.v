module webview

fn test_dialog_defaults() {
	opts := DialogOptions{}
	opts.validate()!
	assert opts.kind == .open_file
	assert opts.title == ''
}

fn test_dialog_rejects_embedded_nul() {
	pick_path(DialogOptions{ title: 'bad\x00title' }) or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_dialog_rejects_long_title() {
	DialogOptions{ title: 'a'.repeat(4097) }.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_dialog_kind_wire_values() {
	assert int(DialogKind.open_file) == 0
	assert int(DialogKind.save_file) == 1
	assert int(DialogKind.folder) == 2
}
