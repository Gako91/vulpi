// Native single-file, save-file and folder dialogs.
module webview

// DialogKind selects the kind of native file chooser.
pub enum DialogKind {
	open_file
	save_file
	folder
}

// DialogOptions configures a native chooser.
pub struct DialogOptions {
pub:
	// kind selects an open, save or folder picker.
	kind DialogKind
	// title is an optional UTF-8 window caption.
	title string
}

// DialogResult distinguishes cancellation from a selected path.
pub struct DialogResult {
pub:
	// cancelled is true when the user dismisses the dialog.
	cancelled bool
	// path is the selected filesystem path, or empty on cancellation.
	path string
}

fn (opts DialogOptions) validate() ! {
	if opts.title.contains('\x00') || opts.title.len > 4096 {
		return InvalidConfigError{
			message: 'webview: invalid dialog title'
		}
	}
}

// pick_path opens a native file or folder chooser on the main UI thread.
// The modal call blocks until selection or cancellation; call from trusted
// host code outside WebView2 message callbacks. It does not open the file
// or grant filesystem capabilities. Cancellation is a successful result.
pub fn pick_path(opts DialogOptions) !DialogResult {
	opts.validate()!
	$if linux || darwin || windows {
		return native_pick_path(opts)
	} $else {
		return UnsupportedError{
			message: 'webview: native dialogs are unsupported on this platform'
		}
	}
}
