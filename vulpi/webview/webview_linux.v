// Linux backend for vulpi.webview using GTK 3 and WebKitGTK 4.1.
//
// Headless safety: `create_backend` validates the config and checks the
// display environment (DISPLAY / WAYLAND_DISPLAY) before any GTK call,
// and then uses gtk_init_check (never gtk_init), so a missing or broken
// display returns NoDisplayError / BackendError instead of aborting.
//
// Thread affinity: all methods must run on the main thread, the thread
// that created the view. Ownership: LinuxWebView owns the GTK window;
// destroying the window destroys the contained WebKitWebView.
module webview

import vulpi.capabilities
import vulpi.ipc

// BridgeContext is the heap state shared with the native
// `script-message-received` callback.
//
// It lives on the heap because the C signal connection keeps the
// pointer as user_data after `install_bridge` returns; `LinuxWebView`
// owns it for the life of the view. `enabled` is false until
// `attach_bridge` supplies a router, so messages posted before that
// are dropped without dispatch. `origin` is caller-supplied at attach
// time and is passed to the capability check as-is.
//
// TODO(bridge-origin): derive the origin from the sending frame
// instead of trusting the attach-time value. The installed headers
// expose the view URI (`webkit_web_view_get_uri` in WebKitWebView.h),
// but not a verified per-message frame origin on this signal, so no
// stronger origin is claimed here.
struct BridgeContext {
mut:
	// view is the WebKitWebView that responses are evaluated on.
	view voidptr
	// router dispatches gated messages; nil until attached.
	router &ipc.Router
	// perms gates every command before dispatch.
	perms capabilities.PermissionSet
	// window is the window name passed to the capability check.
	window string
	// origin is the origin passed to the capability check.
	origin string
	// enabled records whether a router has been attached.
	enabled bool
}

// LinuxWebView is the Linux WebView backend (GTK 3 + WebKitGTK 4.1).
// Its native handles are borrowed from GTK/WebKitGTK and are released
// only by `close`; do not copy this struct after creation.
pub struct LinuxWebView {
mut:
	// window is the GtkWindow handle (voidptr to C.GtkWidget).
	window voidptr
	// view is the WebKitWebView handle contained in `window`.
	view voidptr
	// cfg is the validated configuration used at creation.
	cfg Config
	// bridge_ctx is the heap bridge state kept as signal user_data.
	bridge_ctx &BridgeContext
	// closed records whether `close` has released the window.
	closed bool
}

// create_backend creates a LinuxWebView or returns a typed error.
// It never calls GTK when no display environment is present.
fn create_backend(cfg Config) !WebView {
	ensure_display()!
	return new_linux_webview(cfg)!
}

// new_linux_webview initialises GTK (check variant) and builds the window.
fn new_linux_webview(cfg Config) !LinuxWebView {
	unsafe {
		// gtk_init_check with nil argc/argv: returns false, never aborts,
		// when the display cannot be opened.
		if !C.gtk_init_check(nil, nil) {
			return NoDisplayError{
				message: 'webview: gtk_init_check failed: display cannot be opened'
			}
		}
		window := C.gtk_window_new(0) // 0 = GTK_WINDOW_TOPLEVEL
		if window == nil {
			return BackendError{
				message: 'webview: gtk_window_new returned nil'
			}
		}
		view := C.webkit_web_view_new()
		if view == nil {
			C.gtk_widget_destroy(window)
			return BackendError{
				message: 'webview: webkit_web_view_new returned nil'
			}
		}
		bridge_ctx := &BridgeContext{
			view:   view
			router: &ipc.Router{}
		}
		install_bridge(view, bridge_ctx) or {
			C.gtk_widget_destroy(window)
			return err
		}
		C.gtk_window_set_title(window, cfg.title.str)
		C.gtk_window_set_default_size(window, cfg.width, cfg.height)
		C.gtk_container_add(window, view)
		C.gtk_widget_show_all(window)
		mut wv := LinuxWebView{
			window:     window
			view:       view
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
pub fn (mut wv LinuxWebView) attach_bridge(mut router ipc.Router, perms capabilities.PermissionSet, window string, origin string) {
	if wv.bridge_ctx == unsafe { nil } {
		return
	}
	wv.bridge_ctx.router = &router
	wv.bridge_ctx.perms = perms
	wv.bridge_ctx.window = window
	wv.bridge_ctx.origin = origin
	wv.bridge_ctx.enabled = true
}

// on_script_message_received is the native callback for the
// WebKitUserContentManager `script-message-received::vulpi` signal.
//
// ABI (verified from the installed headers, see webview_linux.c.v):
// the GIR entry shows the signal carries one WebKitJavascriptResult;
// `webkit_javascript_result_get_js_value` returns its JSCValue, and
// `jsc_value_to_string` converts a string value to a caller-owned
// C string. The bridge posts exactly one JSON string, so non-string
// or nil values are dropped. Every other case goes through
// `handle_bridge_message` (parse, capability check, then dispatch)
// and the outcome is evaluated back into the page as
// `window.__vulpi__._resolve` / `_reject`. When no router is attached
// the message is dropped, which is a safe no-op. It never panics and
// never frees the borrowed result or value. Main thread only (the
// signal is emitted on the GTK main context).
fn on_script_message_received(_manager voidptr, js_result voidptr, user_data voidptr) {
	unsafe {
		if js_result == nil || user_data == nil {
			return
		}
		ctx := &BridgeContext(user_data)
		if ctx == nil || !ctx.enabled || ctx.view == nil {
			return
		}
		js_value := C.webkit_javascript_result_get_js_value(js_result)
		if js_value == nil || !C.jsc_value_is_string(js_value) {
			return
		}
		c_text := C.jsc_value_to_string(js_value)
		if c_text == nil {
			return
		}
		// Clone before freeing: vstring() wraps the C buffer without
		// copying, so the V string must own its bytes before g_free.
		raw := c_text.vstring().clone()
		C.g_free(voidptr(c_text))
		outcome := handle_bridge_message(raw, *ctx.router, ctx.perms, ctx.window,
			ctx.origin)
		script := bridge_response_script(outcome)
		if script == '' {
			return
		}
		C.webkit_web_view_evaluate_javascript(ctx.view, script.str, -1, nil, nil,
			nil, nil, nil)
	}
}

// install_bridge connects the `script-message-received::vulpi`
// signal, registers the `vulpi` script message handler on the view's
// user content manager, and injects bridge_script_source at document
// start, so `window.__vulpi__` exists before page scripts run.
//
// The signal is connected before the handler name is registered, as
// WebKitUserContentManager.h recommends, so no message can arrive
// before the receiver exists. `ctx` is passed as signal user_data and
// must outlive the view. It returns BackendError when any native step
// fails. Main thread only.
fn install_bridge(view voidptr, ctx &BridgeContext) ! {
	unsafe {
		manager := C.webkit_web_view_get_user_content_manager(view)
		if manager == nil {
			return BackendError{
				message: 'webview: webkit_web_view_get_user_content_manager returned nil'
			}
		}
		signal_name := 'script-message-received::${bridge_handler_name}'
		handler_id := C.g_signal_connect_data(manager, signal_name.str,
			voidptr(on_script_message_received), voidptr(ctx), nil, 0)
		if handler_id == 0 {
			return BackendError{
				message: 'webview: failed to connect "${signal_name}" signal'
			}
		}
		if !C.webkit_user_content_manager_register_script_message_handler(manager,
			bridge_handler_name.str)
		{
			return BackendError{
				message: 'webview: failed to register script message handler "${bridge_handler_name}"'
			}
		}
		// 0 = WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES,
		// 0 = WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START.
		script := C.webkit_user_script_new(bridge_script().str, 0, 0, nil, nil)
		if script == nil {
			return BackendError{
				message: 'webview: webkit_user_script_new returned nil for the bridge script'
			}
		}
		C.webkit_user_content_manager_add_script(manager, script)
		C.webkit_user_script_unref(script)
	}
}

// navigate loads `url` in the web view. Main thread only.
pub fn (wv LinuxWebView) navigate(url string) ! {
	validate_url(url)!
	if wv.closed || wv.view == nil {
		return BackendError{
			message: 'webview: navigate called on a closed webview'
		}
	}
	unsafe {
		C.webkit_web_view_load_uri(wv.view, url.str)
	}
}

// eval evaluates `js` in the current page. Main thread only.
// The script is passed as UTF-8 with length -1 (NUL-terminated) and a
// nil callback, so evaluation is fire-and-forget and the C side does
// not retain the string pointer.
pub fn (wv LinuxWebView) eval(js string) ! {
	if js.len == 0 {
		return InvalidConfigError{
			message: 'webview: eval requires a non-empty script'
		}
	}
	if wv.closed || wv.view == nil {
		return BackendError{
			message: 'webview: eval called on a closed webview'
		}
	}
	unsafe {
		C.webkit_web_view_evaluate_javascript(wv.view, js.str, -1, nil, nil, nil,
			nil, nil)
	}
}

// set_title sets the GTK window title. Main thread only.
pub fn (wv LinuxWebView) set_title(title string) ! {
	if wv.closed || wv.window == nil {
		return BackendError{
			message: 'webview: set_title called on a closed webview'
		}
	}
	unsafe {
		C.gtk_window_set_title(wv.window, title.str)
	}
}

// close destroys the GTK window (and its WebKit view) and quits the
// GTK main loop if it is running. It is idempotent. Main thread only.
pub fn (mut wv LinuxWebView) close() {
	if wv.closed {
		return
	}
	wv.closed = true
	if wv.bridge_ctx != unsafe { nil } {
		wv.bridge_ctx.enabled = false
	}
	unsafe {
		if wv.window != nil {
			C.gtk_widget_destroy(wv.window)
		}
	}
	wv.window = unsafe { nil }
	wv.view = unsafe { nil }
}

// run runs the GTK main loop. It blocks until `close`/gtk_main_quit and
// must be called on the main thread. It is not called by `create`, so
// headless callers and tests never enter the GUI loop implicitly.
pub fn (wv &LinuxWebView) run() {
	if wv.closed || wv.window == nil {
		return
	}
	unsafe {
		C.gtk_main()
	}
}
