// Module vulpi.platform provides the OS platform abstraction for Vulpi.
//
// It detects the host operating system at compile time and answers
// capability questions with a deny-by-default stance: an unknown OS
// supports nothing, and callers that require a capability receive an
// explicit error instead of a silent fallback.
module platform

// OS identifies an operating system known to Vulpi.
pub enum OS {
	unknown
	linux
	macos
	windows
}

// Capability identifies a native capability an application may request.
// Capabilities are deny-by-default; see `supports` and `require`.
pub enum Capability {
	webview
	multi_window
	tray
	notifications
	clipboard
	filesystem
	shell
}

// detect returns the operating system selected at compile time via
// `$if linux`, `$if macos`, or `$if windows`. Any other target is
// reported as `.unknown`.
pub fn detect() OS {
	$if linux {
		return .linux
	} $else $if macos {
		return .macos
	} $else $if windows {
		return .windows
	} $else {
		return .unknown
	}
}

// supports reports whether the detected operating system supports `cap`.
pub fn supports(cap Capability) bool {
	return supports_on(detect(), cap)
}

// supports_on reports whether `os` supports `cap`. It is the testable
// core of `supports`: `.unknown` supports no capability, while every
// known desktop OS supports the capabilities Vulpi is built on, except
// tray, which currently has a Linux implementation only. A true tray
// result does not guarantee that a desktop session has a tray host.
pub fn supports_on(os OS, cap Capability) bool {
	if cap == .tray {
		return os == .linux
	}
	return match os {
		.linux, .macos, .windows { true }
		.unknown { false }
	}
}

// require returns an explicit error when the detected operating system
// does not support `cap`.
pub fn require(cap Capability) ! {
	require_on(detect(), cap)!
}

// require_on returns an explicit error when `os` does not support `cap`.
pub fn require_on(os OS, cap Capability) ! {
	if !supports_on(os, cap) {
		return error('vulpi.platform: unsupported capability ${cap} on ${os}')
	}
}

// webview_engine returns the system webview engine for the detected OS.
pub fn webview_engine() !string {
	return webview_engine_for(detect())!
}

// webview_engine_for returns the system webview engine for `os`:
// WebKitGTK 4.1 on Linux, WKWebView on macOS, and WebView2 on Windows.
// It returns an explicit error for `.unknown`.
pub fn webview_engine_for(os OS) !string {
	return match os {
		.linux { 'WebKitGTK 4.1' }
		.macos { 'WKWebView' }
		.windows { 'WebView2' }
		.unknown { return error('vulpi.platform: no system webview for ${os}') }
	}
}
