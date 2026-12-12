// Explicit user-controlled launch-at-login registration.
module webview

// AutostartState describes the native registration, including OS approval.
pub enum AutostartState {
	disabled
	enabled
	requires_approval
}

// Autostart identifies the app's own startup entry.
pub struct Autostart {
pub:
	// app_id is the stable app identifier used for its own entry.
	app_id string
}

fn (a Autostart) validate() ! {
	if a.app_id.len < 3 || a.app_id.len > 96 || !a.app_id.contains('.') {
		return error('autostart: expected a reverse-domain application identifier')
	}
	for part in a.app_id.split('.') {
		if part == '' {
			return error('autostart: empty application identifier segment')
		}
		for ch in part {
			if !((ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`) || ch == `_` || ch == `-`) {
				return error('autostart: invalid application identifier')
			}
		}
	}
}

// state reports the current user's launch-at-login registration.
pub fn (a Autostart) state() !AutostartState {
	a.validate()!
	$if linux || darwin || windows {
		return native_autostart(a.app_id, -1)
	} $else {
		return unsupported_error('autostart')
	}
}

// set_enabled changes only this application's startup entry. The host
// must call this only in response to an explicit user preference.
// It registers the current executable, never a supplied command.
pub fn (a Autostart) set_enabled(enabled bool) !AutostartState {
	a.validate()!
	$if linux || darwin || windows {
		return native_autostart(a.app_id, if enabled { 1 } else { 0 })
	} $else {
		return unsupported_error('autostart')
	}
}
