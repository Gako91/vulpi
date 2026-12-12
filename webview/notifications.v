// Native desktop notification submission for trusted host code.
module webview

// NotificationOptions contains the plain-text notification content.
pub struct NotificationOptions {
pub:
	// title is the visible heading.
	title string
	// body is the visible message.
	body string
}

// NotificationState describes submission, not whether the user saw it.
pub enum NotificationState {
	pending
	submitted
	failed
}

// NotificationTicket owns the native submission state. Do not copy it.
// Keep it alive until submission completes; on Windows keep it alive
// while the balloon is visible. All methods are main-thread-only.
pub struct NotificationTicket {
mut:
	handle voidptr
}

fn (opts NotificationOptions) validate() ! {
	if opts.title.trim_space() == '' || opts.body.trim_space() == ''
		|| opts.title.len > 256 || opts.body.len > 4096 || opts.title.contains('\x00')
		|| opts.body.contains('\x00') {
		return InvalidConfigError{
			message: 'webview: invalid notification title or body'
		}
	}
}

// show_notification submits a plain-text notification to the desktop.
// On macOS it requests authorization asynchronously. Keep the UI event
// loop running. No page permission is granted by this host API.
pub fn show_notification(opts NotificationOptions) !NotificationTicket {
	opts.validate()!
	$if linux || darwin || windows {
		return native_notification_show(opts)
	} $else {
		return UnsupportedError{
			message: 'webview: native notifications are unsupported on this platform'
		}
	}
}

// state reports whether the OS accepted the request or it failed.
// A closed ticket has no submission state and returns an error.
pub fn (ticket NotificationTicket) state() !NotificationState {
	if ticket.handle == unsafe { nil } {
		return BackendError{
			message: 'webview: notification ticket is closed'
		}
	}
	$if linux || darwin || windows {
		return native_notification_state(ticket.handle)
	} $else {
		return UnsupportedError{
			message: 'webview: native notifications are unsupported on this platform'
		}
	}
}

// close releases the ticket. Idempotent. Closing does not retract a
// previously submitted Linux or macOS notification. Windows removes the
// temporary notification icon and may dismiss its balloon.
pub fn (mut ticket NotificationTicket) close() {
	if ticket.handle == unsafe { nil } {
		return
	}
	$if linux || darwin || windows {
		native_notification_close(ticket.handle)
	}
	ticket.handle = unsafe { nil }
}
