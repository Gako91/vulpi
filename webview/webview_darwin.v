// Darwin backend for vulpi.webview using WKWebView and Cocoa.
//
// Headless safety: `create_backend` asks the shim whether a display
// exists before creating any window, so a missing display returns
// NoDisplayError instead of aborting. It never calls the Linux
// `ensure_display()` (macOS has no DISPLAY contract).
//
// Thread affinity: all methods must run on the main thread, the thread
// that created the view. Ownership: DarwinWebView owns the opaque shim
// handle; `close` destroys it exactly once.
//
// JS transport deviation: none. WKWebView exposes the same
// `window.webkit.messageHandlers.vulpi` name as WebKitGTK, so
// `bridge_script()` is injected unchanged at document start.
module webview

import vulpi.capabilities
import vulpi.ipc

$if darwin {
	// DarwinWebView is the macOS WebView backend (WKWebView + Cocoa).
	// Its native handle is owned by the shim and is released only by
	// `close`; do not copy this struct after creation.
	pub struct DarwinWebView {
	mut:
		// handle is the opaque shim handle (window + web view pair).
		handle voidptr
		// cfg is the validated configuration used at creation.
		cfg Config
		// bridge_ctx is the heap bridge state kept as callback ctx.
		bridge_ctx &BridgeContext
		// closed records whether `close` has released the handle.
		closed bool
	}

	// create_backend creates a DarwinWebView or returns a typed error.
	fn create_backend(cfg Config) !WebView {
		return new_darwin_webview(cfg)!
	}

	// new_darwin_webview checks display availability and builds the window.
	fn new_darwin_webview(cfg Config) !DarwinWebView {
		unsafe {
			if C.vulpi_darwin_gui_available() == 0 {
				return NoDisplayError{
					message: 'webview: no display available (Darwin WindowServer unavailable)'
				}
			}
			bridge_ctx := &BridgeContext{
				router: &ipc.Router{}
			}
			debug_flag := if cfg.debug { 1 } else { 0 }
			handle := C.vulpi_darwin_create(cfg.title.str, cfg.width, cfg.height,
				bridge_script().str, bridge_handler_name.str, debug_flag,
				voidptr(on_darwin_script_message), voidptr(bridge_ctx))
			if handle == nil {
				return BackendError{
					message: 'webview: vulpi_darwin_create returned nil'
				}
			}
			bridge_ctx.view = handle
			mut wv := DarwinWebView{
				handle:     handle
				cfg:        cfg
				bridge_ctx: bridge_ctx
			}
			if cfg.url != '' {
				wv.navigate(cfg.url) or {
					wv.close()
					return err
				}
			}
			return wv
		}
	}

	// attach_bridge supplies the IPC router and capability set used to
	// dispatch bridge messages from this view.
	//
	// `window` and `origin` are passed to
	// `capabilities.PermissionSet.check` for every message. Until this is
	// called, the native callback drops every message without dispatch.
	// Call it on the main thread, before page scripts can post messages
	// that must be handled.
	pub fn (mut wv DarwinWebView) attach_bridge(mut router ipc.Router, perms capabilities.PermissionSet, window string, origin string) {
		if wv.bridge_ctx == unsafe { nil } {
			return
		}
		wv.bridge_ctx.router = &router
		wv.bridge_ctx.perms = perms
		wv.bridge_ctx.window = window
		wv.bridge_ctx.origin = origin
		wv.bridge_ctx.enabled = true
	}

	// on_darwin_script_message is the shim callback for script messages.
	//
	// The shim guarantees `c_text` is a non-nil UTF-8 string for string
	// bodies only (non-string bodies are dropped in Objective-C, mirroring
	// the Linux guard) and frees its copy after this returns, so the text
	// is cloned first. Every message goes through `handle_bridge_message`
	// and the outcome is evaluated back via `bridge_response_script`.
	// When no router is attached the message is dropped. It never panics.
	fn on_darwin_script_message(user_data voidptr, c_text &char) {
		unsafe {
			if user_data == nil || c_text == nil {
				return
			}
			ctx := &BridgeContext(user_data)
			if ctx == nil || !ctx.enabled || ctx.view == nil {
				return
			}
			raw := c_text.vstring().clone()
			outcome := handle_bridge_message(raw, *ctx.router, ctx.perms, ctx.window,
				ctx.origin)
			script := bridge_response_script(outcome)
			if script == '' {
				return
			}
			C.vulpi_darwin_eval(ctx.view, script.str)
		}
	}

	// navigate loads `url` in the web view. Main thread only.
	pub fn (wv DarwinWebView) navigate(url string) ! {
		validate_url(url)!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: navigate called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_navigate(wv.handle, url.str)
		}
	}

	// eval evaluates `js` in the current page. Main thread only.
	// Evaluation is fire-and-forget; the shim copies the string
	// synchronously and does not retain the pointer.
	pub fn (wv DarwinWebView) eval(js string) ! {
		if js.len == 0 {
			return InvalidConfigError{
				message: 'webview: eval requires a non-empty script'
			}
		}
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: eval called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_eval(wv.handle, js.str)
		}
	}

	// set_title sets the NSWindow title. Main thread only.
	pub fn (wv DarwinWebView) set_title(title string) ! {
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: set_title called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_set_title(wv.handle, title.str)
		}
	}

	// close destroys the shim handle and wakes the run loop if it is
	// running. It is idempotent. Main thread only.
	pub fn (mut wv DarwinWebView) close() {
		if wv.closed {
			return
		}
		wv.closed = true
		if wv.bridge_ctx != unsafe { nil } {
			wv.bridge_ctx.enabled = false
		}
		unsafe {
			if wv.handle != nil {
				C.vulpi_darwin_destroy(wv.handle)
			}
		}
		wv.handle = unsafe { nil }
	}

	// run runs the NSApplication run loop. It blocks until `close` and
	// must be called on the main thread. It is not called by `create`, so
	// headless callers and tests never enter the GUI loop implicitly.
	pub fn (wv &DarwinWebView) run() {
		if wv.closed || wv.handle == nil {
			return
		}
		unsafe {
			if C.vulpi_darwin_is_closed(wv.handle) != 0 {
				return
			}
			C.vulpi_darwin_run(wv.handle)
		}
	}

	// run_tray enters the native tray loop; the handle is closed on return.
	fn (mut wv DarwinWebView) run_tray(cfg TrayConfig) ! {
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: cannot run tray on a closed webview'
			}
		}
		result := unsafe { C.vulpi_darwin_run_tray(wv.handle, cfg.icon_name.str, cfg.tooltip.str) }
		if result == 0 {
			return BackendError{
				message: 'webview: could not create native tray icon'
			}
		}
		wv.close()
	}
}
