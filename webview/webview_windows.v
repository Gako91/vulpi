// Windows backend for vulpi.webview using WebView2.
//
// Thread affinity: all methods must run on the main thread, the thread
// that created the view. Ownership: WindowsWebView owns the opaque shim
// handle; `close` destroys it exactly once.
//
// JS transport: WebView2 posts through `window.chrome.webview`, so a
// two-line adapter defines `window.webkit.messageHandlers.vulpi` ahead
// of the unchanged `bridge_script()`. `bridge.v` and the wire format
// stay untouched. Responses are evaluated via ExecuteScript with
// `bridge_response_script` (see on_windows_script_message).
module webview

import vulpi.capabilities
import vulpi.ipc

$if windows {
	// webview2_adapter_script maps the WebKit handler name onto
	// window.chrome.webview.postMessage (ADR 0007). It must be injected
	// ahead of bridge_script() at document start.
	const webview2_adapter_script = 'window.webkit={messageHandlers:{vulpi:{postMessage:s=>window.chrome.webview.postMessage(s)}}};'

	// WindowsWebView is the Windows WebView backend (WebView2 + Win32).
	// Its native handle is owned by the shim and is released only by
	// `close`; do not copy this struct after creation.
	pub struct WindowsWebView {
	mut:
		// handle is the opaque shim handle (window + controller pair).
		handle voidptr
		// cfg is the validated configuration used at creation.
		cfg Config
		// bridge_ctx is the heap bridge state kept as callback ctx.
		bridge_ctx &BridgeContext
		// closed records whether `close` has released the handle.
		closed bool
	}

	// create_backend creates a WindowsWebView or returns a typed error.
	fn create_backend(cfg Config) !WebView {
		return new_windows_webview(cfg)!
	}

	// new_windows_webview builds the window via the synchronous shim create.
	fn new_windows_webview(cfg Config) !WindowsWebView {
		unsafe {
			bridge_ctx := &BridgeContext{
				router: &ipc.Router{}
			}
			debug_flag := if cfg.debug { 1 } else { 0 }
			combined_script := webview2_adapter_script + '\n' + bridge_script()
			mut hresult := 0
			handle := C.vulpi_wv2_create(cfg.title.str, cfg.width, cfg.height,
				combined_script.str, debug_flag, voidptr(on_windows_script_message),
				voidptr(bridge_ctx), 10000, &hresult)
			if handle == nil {
				return BackendError{
					message: 'webview: vulpi_wv2_create failed (HRESULT ${hresult})'
				}
			}
			bridge_ctx.view = handle
			mut wv := WindowsWebView{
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
	pub fn (mut wv WindowsWebView) attach_bridge(mut router ipc.Router, perms capabilities.PermissionSet, window string, origin string) {
		if wv.bridge_ctx == unsafe { nil } {
			return
		}
		wv.bridge_ctx.router = &router
		wv.bridge_ctx.perms = perms
		wv.bridge_ctx.window = window
		wv.bridge_ctx.origin = origin
		wv.bridge_ctx.enabled = true
	}

	// on_windows_script_message is the shim callback for WebMessages.
	//
	// The shim guarantees `c_text` is a non-nil UTF-8 string for string
	// bodies only (non-string bodies are dropped in C++) and frees its
	// owning copy after this returns, so the text is cloned first. Every
	// message goes through `handle_bridge_message` and the outcome is
	// evaluated back via `bridge_response_script` (ExecuteScript). When
	// no router is attached the message is dropped. It never panics.
	fn on_windows_script_message(user_data voidptr, c_text &char) {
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
			C.vulpi_wv2_eval(ctx.view, script.str)
		}
	}

	// navigate loads `url` in the web view. Main thread only.
	pub fn (wv WindowsWebView) navigate(url string) ! {
		validate_url(url)!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: navigate called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_navigate(wv.handle, url.str)
		}
	}

	// eval evaluates `js` in the current page. Main thread only.
	// Evaluation is fire-and-forget; the shim copies the string
	// synchronously and does not retain the pointer.
	pub fn (wv WindowsWebView) eval(js string) ! {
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
			C.vulpi_wv2_eval(wv.handle, js.str)
		}
	}

	// set_title sets the Win32 window title. Main thread only.
	pub fn (wv WindowsWebView) set_title(title string) ! {
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: set_title called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_set_title(wv.handle, title.str)
		}
	}

	// close destroys the shim handle and wakes the run loop if it is
	// running. It is idempotent. Main thread only.
	pub fn (mut wv WindowsWebView) close() {
		if wv.closed {
			return
		}
		wv.closed = true
		if wv.bridge_ctx != unsafe { nil } {
			wv.bridge_ctx.enabled = false
		}
		unsafe {
			if wv.handle != nil {
				C.vulpi_wv2_destroy(wv.handle)
			}
		}
		wv.handle = unsafe { nil }
	}

	// run runs the Win32 message loop. It blocks until `close` and
	// must be called on the main thread. It is not called by `create`, so
	// headless callers and tests never enter the GUI loop implicitly.
	pub fn (wv &WindowsWebView) run() {
		if wv.closed || wv.handle == nil {
			return
		}
		unsafe {
			if C.vulpi_wv2_is_closed(wv.handle) != 0 {
				return
			}
			C.vulpi_wv2_run(wv.handle)
		}
	}

	// run_tray enters the native tray loop; the handle is closed on return.
	fn (mut wv WindowsWebView) run_tray(cfg TrayConfig) ! {
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: cannot run tray on a closed webview'
			}
		}
		result := unsafe { C.vulpi_wv2_run_tray(wv.handle, cfg.icon_name.str, cfg.tooltip.str) }
		if result == 0 {
			return BackendError{
				message: 'webview: could not create native tray icon'
			}
		}
		wv.close()
	}
}
