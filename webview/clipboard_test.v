module webview

fn test_clipboard_accepts_empty_and_unicode_text() {
	validate_clipboard_text('')!
	validate_clipboard_text('Vulpi 🦊\n你好')!
}

fn test_clipboard_rejects_nul() {
	validate_clipboard_text('a\x00b') or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_clipboard_rejects_oversized_text() {
	validate_clipboard_text('a'.repeat(clipboard_max_bytes + 1)) or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_clipboard_missing_text_is_distinct_from_empty() {
	assert !ClipboardText{}.has_text
	assert ClipboardText{ has_text: true }.has_text
}
