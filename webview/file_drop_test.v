module webview

fn test_file_drop_title_validation() {
	validate_drop_title('Drop a file')!
}

fn test_file_drop_invalid_title() {
	for title in ['', 'a\0b', 'a'.repeat(257)] {
		validate_drop_title(title) or {
			assert err.msg().contains('title')
			continue
		}
		assert false
	}
}

fn test_file_drop_closed_zone() {
	mut zone := FileDropZone{}
	zone.close()
	zone.close()
	assert zone.handle == unsafe { nil }
}
