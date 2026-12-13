// Native single/multi-file, save-file, folder, and message/confirm dialogs.
module webview

import vulpi.capabilities

// DialogKind selects the kind of native file chooser.
pub enum DialogKind {
	open_file
	save_file
	folder
}

// FileFilter restricts selectable files in open/save dialogs by extension.
pub struct FileFilter {
pub:
	// name is the human-readable filter label (e.g. `Audio files`).
	name string
	// extensions lists lowercase extensions without leading dots (e.g. `['mp3', 'wav']`).
	extensions []string
}

// DialogOptions configures a native chooser.
pub struct DialogOptions {
pub:
	// kind selects an open, save or folder picker.
	kind DialogKind
	// title is an optional UTF-8 window caption.
	title string
	// default_path is an optional initial directory or preselected path.
	default_path string
	// default_name is an optional suggested filename for save dialogs.
	default_name string
	// filters restricts selectable file extensions when non-empty.
	filters []FileFilter
	// multiple allows selecting more than one file in `open_file` dialogs.
	multiple bool
	// confirm_overwrite prompts before replacing an existing file in `save_file` dialogs.
	confirm_overwrite bool = true
}

// DialogResult distinguishes cancellation from selected path(s).
pub struct DialogResult {
pub:
	// cancelled is true when the user dismisses the dialog.
	cancelled bool
	// path is the primary selected filesystem path, or empty on cancellation.
	path string
	// paths lists all selected filesystem paths (including multi-select results).
	paths []string
}

// MessageDialogKind selects the icon and severity of a native message dialog.
pub enum MessageDialogKind {
	info
	warning
	error
	confirm
}

// MessageDialogButtons selects the button layout of a native message dialog.
pub enum MessageDialogButtons {
	ok
	ok_cancel
	yes_no
}

// MessageDialogOptions configures a native message, confirmation, or error dialog.
pub struct MessageDialogOptions {
pub:
	// kind selects info, warning, error, or confirm style.
	kind MessageDialogKind = .info
	// buttons selects `ok`, `ok_cancel`, or `yes_no` buttons.
	buttons MessageDialogButtons = .ok
	// title is the UTF-8 dialog window/heading caption.
	title string
	// message is the UTF-8 body text shown to the user.
	message string
	// ok_label overrides the primary confirm/accept button caption when supported.
	ok_label string
	// cancel_label overrides the secondary cancel/no button caption when supported.
	cancel_label string
}

// MessageDialogResult captures the button choice from `show_message_dialog`.
pub struct MessageDialogResult {
pub:
	// confirmed is true when the user selected OK / Yes.
	confirmed bool
	// button is the normalized chosen button label (`ok`, `cancel`, `yes`, `no`, or custom label).
	button string
}

// DialogAsyncCallback receives the outcome of `pick_path_async`.
pub type DialogAsyncCallback = fn (result DialogResult, err_msg string)

// MessageDialogAsyncCallback receives the outcome of `show_message_dialog_async`.
pub type MessageDialogAsyncCallback = fn (result MessageDialogResult, err_msg string)

fn (opts DialogOptions) validate() ! {
	if opts.title.contains('\x00') || opts.title.len > 4096 {
		return InvalidConfigError{
			message: 'webview: invalid dialog title'
		}
	}
	if opts.default_path.contains('\x00') || opts.default_path.len > 8192 {
		return InvalidConfigError{
			message: 'webview: invalid dialog default_path'
		}
	}
	if opts.default_name.contains('\x00') || opts.default_name.len > 1024
		|| opts.default_name.contains('/') || opts.default_name.contains('\\') {
		return InvalidConfigError{
			message: 'webview: invalid dialog default_name'
		}
	}
	_ = encode_dialog_filters(opts.filters)!
}

fn (opts MessageDialogOptions) validate() ! {
	if opts.title.contains('\x00') || opts.title.len > 4096 || opts.message.contains('\x00')
		|| opts.message.len > 16384 || opts.ok_label.contains('\x00')
		|| opts.cancel_label.contains('\x00') {
		return InvalidConfigError{
			message: 'webview: invalid message dialog options'
		}
	}
}

// encode_dialog_filters validates `filters` and encodes them into the
// C ABI wire format (`Name|ext1,ext2\n...`).
fn encode_dialog_filters(filters []FileFilter) !string {
	mut lines := []string{cap: filters.len}
	for flt in filters {
		name := flt.name.trim_space()
		if name == '' || name.contains('\x00') || name.contains('\n') || name.contains('|') {
			return InvalidConfigError{
				message: 'webview: invalid file filter name "${flt.name}"'
			}
		}
		if flt.extensions.len == 0 {
			return InvalidConfigError{
				message: 'webview: file filter "${name}" must include at least one extension'
			}
		}
		mut exts := []string{cap: flt.extensions.len}
		for raw_ext in flt.extensions {
			ext := raw_ext.trim_space().trim_left('.')
			if ext == '' || ext.contains('\x00') || ext.contains('\n') || ext.contains('|')
				|| ext.contains(',') || ext.contains(';') || ext.contains('*') || ext.contains('/')
				|| ext.contains('\\') {
				return InvalidConfigError{
					message: 'webview: invalid file filter extension "${raw_ext}"'
				}
			}
			exts << ext.to_lower()
		}
		lines << '${name}|${exts.join(',')}'
	}
	return lines.join('\n')
}

// pick_path opens a native file or folder chooser on the main UI thread.
// Cancellation returns `DialogResult{ cancelled: true }`.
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

// pick_path_with_grants opens a native file/folder dialog and automatically
// issues scoped `DynamicGrant` entries in `grants` for any non-cancelled paths
// (`.read` for open files, `.read_write` for save targets, `.dir` for folders).
pub fn pick_path_with_grants(opts DialogOptions, mut grants capabilities.GrantRegistry, webview_id string, persistent bool) !DialogResult {
	res := pick_path(opts)!
	if res.cancelled {
		return res
	}
	mut targets := res.paths.clone()
	if targets.len == 0 && res.path != '' {
		targets << res.path
	}
	if targets.len > 0 {
		mode := match opts.kind {
			.open_file { capabilities.GrantMode.read }
			.save_file { capabilities.GrantMode.read_write }
			.folder { capabilities.GrantMode.dir }
		}
		grants.grant_dialog_paths(targets, mode, webview_id, persistent)!
	}
	return res
}

// pick_path_async validates `opts` and schedules `pick_path` on the main UI
// thread via `dispatch_main`, delivering results to `cb` without blocking.
pub fn pick_path_async(opts DialogOptions, cb DialogAsyncCallback) ! {
	opts.validate()!
	dispatch_main(fn [opts, cb] () {
		res := pick_path(opts) or {
			if cb != unsafe { nil } {
				cb(DialogResult{
					cancelled: true
				}, err.msg())
			}
			return
		}
		if cb != unsafe { nil } {
			cb(res, '')
		}
	})!
}

// show_message_dialog opens a native modal message, confirmation, or error
// dialog on the main UI thread.
pub fn show_message_dialog(opts MessageDialogOptions) !MessageDialogResult {
	opts.validate()!
	$if linux || darwin || windows {
		return native_show_message_dialog(opts)
	} $else {
		return UnsupportedError{
			message: 'webview: native dialogs are unsupported on this platform'
		}
	}
}

// show_message_dialog_async validates `opts` and schedules `show_message_dialog`
// on the main UI thread via `dispatch_main`, delivering results to `cb`.
pub fn show_message_dialog_async(opts MessageDialogOptions, cb MessageDialogAsyncCallback) ! {
	opts.validate()!
	dispatch_main(fn [opts, cb] () {
		res := show_message_dialog(opts) or {
			if cb != unsafe { nil } {
				cb(MessageDialogResult{}, err.msg())
			}
			return
		}
		if cb != unsafe { nil } {
			cb(res, '')
		}
	})!
}
