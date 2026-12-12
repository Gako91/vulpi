// Native normal-window geometry and persistent state helpers.
module webview

import x.json2
import vulpi.plugins.storage

// WindowBounds stores normal (not maximized or minimized) window geometry.
// Coordinates and units are native to the current platform.
pub struct WindowBounds {
pub:
	// x is the native horizontal position.
	x int
	// y is the native vertical position.
	y int
	// width is the native width.
	width int
	// height is the native height.
	height int
	// has_position is false when the compositor does not expose placement.
	has_position bool
}

// validate rejects unreasonable saved geometry before calling native APIs.
pub fn (bounds WindowBounds) validate() ! {
	if bounds.width < 1 || bounds.width > 16384 || bounds.height < 1
		|| bounds.height > 16384 || bounds.x < -100000 || bounds.x > 100000
		|| bounds.y < -100000 || bounds.y > 100000 {
		return InvalidConfigError{
			message: 'webview: invalid saved window bounds'
		}
	}
}

// WindowBoundsHost is the optional geometry interface of native backends.
pub interface WindowBoundsHost {
	capture_bounds() !WindowBounds
	restore_bounds(bounds WindowBounds) !
}

// capture_window_bounds reads native normal-window geometry on the UI thread.
pub fn capture_window_bounds(view WebView) !WindowBounds {
	$if linux {
		if view is LinuxWebView {
			return view.capture_bounds()
		}
	} $else $if darwin {
		if view is DarwinWebView {
			return view.capture_bounds()
		}
	} $else $if windows {
		if view is WindowsWebView {
			return view.capture_bounds()
		}
	}
	return unsupported_error('window bounds')
}

// restore_window_bounds applies saved geometry on the UI thread.
pub fn restore_window_bounds(view WebView, bounds WindowBounds) ! {
	bounds.validate()!
	$if linux {
		if view is LinuxWebView {
			view.restore_bounds(bounds)!
			return
		}
	} $else $if darwin {
		if view is DarwinWebView {
			view.restore_bounds(bounds)!
			return
		}
	} $else $if windows {
		if view is WindowsWebView {
			view.restore_bounds(bounds)!
			return
		}
	}
	return unsupported_error('window bounds')
}

// save_window_bounds persists a validated geometry snapshot in an app-owned store.
pub fn save_window_bounds(store storage.Store, key string, bounds WindowBounds) ! {
	bounds.validate()!
	store.set(key, json2.encode(bounds))!
}

// load_window_bounds loads and validates a previously saved snapshot.
pub fn load_window_bounds(store storage.Store, key string) !WindowBounds {
	bounds := json2.decode[WindowBounds](store.get(key)!)!
	bounds.validate()!
	return bounds
}
