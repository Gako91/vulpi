// Native host-owned file drop inboxes.
module webview

// FileDropZone owns one native file-drop panel. Do not copy it.
pub struct FileDropZone {
mut:
	handle voidptr
}

// FileDrop describes a pending user-dropped local filesystem path.
pub struct FileDrop {
pub:
	// found is true when an item was available.
	found bool
	// path is an untrusted local path supplied by the desktop.
	path string
}

// open_file_drop_zone opens a separate native file-drop panel on the
// UI thread. The host must keep the GUI event loop running. No file
// is read or granted to web content by the panel.
pub fn open_file_drop_zone(title string) !FileDropZone {
	assert_main_thread()!
	validate_drop_title(title)!
	$if linux || darwin || windows {
		return native_file_drop_open(title)
	} $else {
		return unsupported_error('file drop')
	}
}

fn validate_drop_title(title string) ! {
	if title.trim_space() == '' || title.len > 256 || title.contains('\0') {
		return error('file drop: invalid panel title')
	}
}

// take consumes one pending path. Empty queues return found=false.
// The host must independently authorize and validate filesystem access.
pub fn (zone FileDropZone) take() !FileDrop {
	assert_main_thread()!
	if zone.handle == unsafe { nil } {
		return error('file drop: panel is closed')
	}
	$if linux || darwin || windows {
		return native_file_drop_take(zone.handle)
	} $else {
		return unsupported_error('file drop')
	}
}

// close discards queued paths and destroys the native panel. Idempotent;
// call on the UI thread.
pub fn (mut zone FileDropZone) close() {
	if zone.handle == unsafe { nil } {
		return
	}
	$if linux || darwin || windows {
		native_file_drop_close(zone.handle)
	}
	zone.handle = unsafe { nil }
}
