// Module vulpi.webview provides system webview bindings for Vulpi.
//
// The system webview is the default: WebKitGTK 4.1 on Linux, WKWebView
// on macOS, and WebView2 on Windows. No browser engine is bundled.
//
// FFI boundary (all backends):
//   - Ownership: V owns the WebView value returned by `create`. Native
//     window and view handles are borrowed by the backend struct and are
//     released only by that backend (Linux: `close` destroys the GTK
//     window, which destroys the contained WebKit view). Callers must
//     never free native handles directly and must not copy a backend
//     value after creation.
//   - Thread affinity: every WebView method and `create` must run on the
//     main thread. GTK and WebKitGTK require all calls on the thread
//     that called `gtk_init_check`; Vulpi therefore never dispatches
//     webview calls from worker threads.
//   - String encoding: all strings crossing the FFI boundary are UTF-8.
//     V `string` values are passed as NUL-terminated UTF-8 via `.str`
//     (`&char`); native code must not retain those pointers after the
//     call returns, so backends copy by passing them only to C functions
//     that copy synchronously (gtk_window_set_title,
//     webkit_web_view_load_uri, webkit_web_view_evaluate_javascript).
//   - Errors: backends never abort on a missing display or a failed
//     native call. They return a typed error (see below) instead.
module webview

import os

// Config configures a WebView created by `create`.
pub struct Config {
pub:
	// title is the initial window title. It may be empty.
	title string = 'Vulpi'
	// width is the initial window width in pixels (1 to 16384).
	width int = 1024
	// height is the initial window height in pixels (1 to 16384).
	height int = 768
	// url is the initial URL to load. Empty means no initial navigation.
	url string
	// debug enables developer tooling where the backend supports it.
	debug bool
}

// WebView is a system webview instance.
//
// All methods must be called on the main thread (see module docs) and
// return an error instead of panicking on backend failure.
pub interface WebView {
	// navigate loads `url` (UTF-8, http/https/file/about schemes only).
	navigate(url string) !
	// eval evaluates `js` (UTF-8, non-empty) in the current page.
	eval(js string) !
	// set_title sets the window title to `title` (UTF-8).
	set_title(title string) !
}

// UnsupportedError is returned on platforms without a webview backend,
// or when the native backend is unavailable at build time.
pub struct UnsupportedError {
pub:
	// message is the human-readable error message.
	message string
}

// msg returns the UnsupportedError message (IError).
pub fn (e UnsupportedError) msg() string {
	return e.message
}

// code returns 1 for UnsupportedError (IError).
pub fn (e UnsupportedError) code() int {
	return 1
}

// NoDisplayError is returned by `create` when no display is available,
// so headless processes fail gracefully instead of crashing in GTK.
pub struct NoDisplayError {
pub:
	// message is the human-readable error message.
	message string
}

// msg returns the NoDisplayError message (IError).
pub fn (e NoDisplayError) msg() string {
	return e.message
}

// code returns 2 for NoDisplayError (IError).
pub fn (e NoDisplayError) code() int {
	return 2
}

// InvalidConfigError is returned when a Config or method argument is invalid.
pub struct InvalidConfigError {
pub:
	// message is the human-readable error message.
	message string
}

// msg returns the InvalidConfigError message (IError).
pub fn (e InvalidConfigError) msg() string {
	return e.message
}

// code returns 3 for InvalidConfigError (IError).
pub fn (e InvalidConfigError) code() int {
	return 3
}

// BackendError is returned when a native backend call fails.
pub struct BackendError {
pub:
	// message is the human-readable error message.
	message string
}

// msg returns the BackendError message (IError).
pub fn (e BackendError) msg() string {
	return e.message
}

// code returns 4 for BackendError (IError).
pub fn (e BackendError) code() int {
	return 4
}

// validate checks `cfg` and returns InvalidConfigError on bad input.
pub fn (cfg Config) validate() ! {
	if cfg.width < 1 || cfg.width > 16384 {
		return InvalidConfigError{
			message: 'webview: width must be between 1 and 16384, got ${cfg.width}'
		}
	}
	if cfg.height < 1 || cfg.height > 16384 {
		return InvalidConfigError{
			message: 'webview: height must be between 1 and 16384, got ${cfg.height}'
		}
	}
	if cfg.url != '' {
		validate_url(cfg.url)!
	}
}

// validate_url checks that `url` uses an allowed scheme.
pub fn validate_url(url string) ! {
	if url.starts_with('https://') || url.starts_with('http://')
		|| url.starts_with('file://') || url.starts_with('about:') {
		return
	}
	return InvalidConfigError{
		message: 'webview: url must use http://, https://, file:// or about: scheme, got "${url}"'
	}
}

// has_display reports whether a display appears to be available.
// It checks DISPLAY first and then WAYLAND_DISPLAY, without touching GTK.
pub fn has_display() bool {
	if display := os.getenv_opt('DISPLAY') {
		if display.len > 0 {
			return true
		}
	}
	if wayland := os.getenv_opt('WAYLAND_DISPLAY') {
		if wayland.len > 0 {
			return true
		}
	}
	return false
}

// ensure_display returns NoDisplayError when no display is available.
pub fn ensure_display() ! {
	if !has_display() {
		return NoDisplayError{
			message: 'webview: no display available (DISPLAY and WAYLAND_DISPLAY are unset or empty)'
		}
	}
}

// unsupported_error builds an UnsupportedError for `platform`.
pub fn unsupported_error(platform string) UnsupportedError {
	return UnsupportedError{
		message: 'webview: unsupported platform "${platform}": no system webview backend available (Linux uses WebKitGTK 4.1, macOS WKWebView, Windows WebView2)'
	}
}

// create validates `cfg`, checks for a display, and creates a WebView
// using the platform backend.
//
// On unsupported platforms it returns UnsupportedError. On Linux with
// no display it returns NoDisplayError before any GTK call, so it is
// safe to call from headless processes, CI, and tests.
pub fn create(cfg Config) !WebView {
	cfg.validate()!
	return create_backend(cfg)
}
