// Darwin C FFI declarations for vulpi.webview (WKWebView / Cocoa).
//
// This file is the only Darwin place that declares C symbols. The
// real Objective-C implementation lives in webview_darwin_shim.m and
// is textually included here on Darwin only (ADR 0006 Step 0 verdict:
// textual Objective-C inclusion PASS on macos-15). See webview.v for
// the documented FFI boundary: V-owned WebView, main-thread-only
// calls, and UTF-8 `.str` strings that native code must not retain.
module webview

$if darwin {
	#flag darwin -framework Cocoa -framework WebKit
	#flag darwin -mmacosx-version-min=11.0
	#include "@VMODROOT/webview_darwin_shim.m"

	// vulpi_darwin_gui_available reports whether a main display exists (1/0).
	fn C.vulpi_darwin_gui_available() int

	// vulpi_darwin_create builds the NSWindow/WKWebView pair, registers
	// the script message handler `handler_name`, injects `bridge_script`
	// at document start, and returns an opaque handle or nil on failure.
	// `callback` is `fn (ctx voidptr, text &char)`; `ctx` is passed back
	// verbatim. All strings are copied synchronously by the shim.
	fn C.vulpi_darwin_create(title &char, width int, height int, bridge_script &char, handler_name &char, debug int, callback voidptr, ctx voidptr) voidptr

	// vulpi_darwin_destroy removes the handler, closes the window, wakes
	// the run loop, and releases the handle. It is nil-safe.
	fn C.vulpi_darwin_destroy(handle voidptr)

	// vulpi_darwin_navigate loads `url` (UTF-8, copied synchronously).
	fn C.vulpi_darwin_navigate(handle voidptr, url &char)

	// vulpi_darwin_eval evaluates `script` (UTF-8) fire-and-forget.
	fn C.vulpi_darwin_eval(handle voidptr, script &char)

	// vulpi_darwin_set_title sets the window title (UTF-8, copied).
	fn C.vulpi_darwin_set_title(handle voidptr, title &char)

	// vulpi_darwin_is_closed reports the handle closed flag (1/0).
	fn C.vulpi_darwin_is_closed(handle voidptr) int

	// vulpi_darwin_run runs the NSApplication run loop until close/stop.
	fn C.vulpi_darwin_run(handle voidptr)

	// vulpi_darwin_run_tray runs the native tray loop; 0 means setup failed.
	fn C.vulpi_darwin_run_tray(handle voidptr, icon_name &char, tooltip &char) int
}
