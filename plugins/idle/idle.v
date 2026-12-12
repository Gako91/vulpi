// Module vulpi.plugins.idle queries OS user input idle time (`idle.user_idle_ms`)
// across macOS (`CGEventSourceSecondsSinceLastEventType`), Linux (Wayland/GNOME
// DBus IdleMonitor + dynamic X11 MIT-SCREEN-SAVER), and Windows (`GetLastInputInfo`).
module idle

// IdleQueryFn queries the OS user idle duration in milliseconds, returning `none`
// when unavailable (e.g. headless CI sessions).
pub type IdleQueryFn = fn () ?u64

// IdleDetector inspects host user inactivity duration.
pub struct IdleDetector {
pub:
	// query performs the platform idle probe (injectable for tests).
	query IdleQueryFn = platform_user_idle_ms
}

// new_idle_detector creates a default `IdleDetector`.
pub fn new_idle_detector() IdleDetector {
	return IdleDetector{}
}

// user_idle_ms returns milliseconds since the last user input event, or `none`
// when running in an unsupported or headless session.
pub fn user_idle_ms() ?u64 {
	return platform_user_idle_ms()
}

// user_idle_ms returns milliseconds since the last user input event via `d.query`.
pub fn (d IdleDetector) user_idle_ms() ?u64 {
	return d.query()
}

// user_idle_json formats `user_idle_ms` for the Track E wire contract (`"1234"` or `"null"`).
pub fn (d IdleDetector) user_idle_json() string {
	if ms := d.user_idle_ms() {
		return ms.str()
	}
	return 'null'
}
