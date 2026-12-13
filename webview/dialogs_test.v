module webview

import vulpi.capabilities

fn test_dialog_defaults() {
	opts := DialogOptions{}
	opts.validate()!
	assert opts.kind == .open_file
	assert opts.title == ''
	assert opts.confirm_overwrite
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

fn test_dialog_filters_and_message_validation() {
	spec := encode_dialog_filters([
		FileFilter{
			name:       'Audio'
			extensions: ['.mp3', 'WAV']
		},
		FileFilter{
			name:       'Documents'
			extensions: ['pdf', 'md']
		},
	])!
	assert spec == 'Audio|mp3,wav\nDocuments|pdf,md'

	DialogOptions{
		title:        'Export'
		default_path: '/tmp'
		default_name: 'track.mp3'
		filters:      [
			FileFilter{
				name:       'Bad|Name'
				extensions: ['mp3']
			},
		]
	}.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_dialog_default_name_rejects_traversal() {
	DialogOptions{
		kind:         .save_file
		default_name: '../escape.txt'
	}.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_message_dialog_validation_and_grant_helper() {
	MessageDialogOptions{
		kind:         .confirm
		buttons:      .yes_no
		title:        'Confirm Export'
		message:      'Overwrite existing file?'
		ok_label:     'Overwrite'
		cancel_label: 'Keep'
	}.validate()!

	mut grants := capabilities.new_grant_registry()
	issued := grants.grant_dialog_paths(['/tmp/out.mp3'], .read_write, 'main', false)!
	assert issued.len == 1
	assert grants.check('/tmp/out.mp3', .write, 'main')
}
