// Darwin backend for vulpi.webview using WKWebView and Cocoa.
//
// Headless safety: `create_backend` asks the shim whether a display
// exists before creating any window, so a missing display returns
// NoDisplayError instead of aborting.
//
// Thread affinity: all methods must run on the main thread, the thread
// that created the view. Ownership: DarwinWebView owns the opaque shim
// handle; `close` destroys it exactly once.
module webview

import sync
import vulpi.capabilities
import vulpi.ipc

$if darwin {
	// DarwinNavGuard holds pinned navigation config per view ID.
	@[heap]
	struct DarwinNavGuard {
		cfg Config
	}

	@[heap]
	struct DarwinGuardRegistry {
	mut:
		mu     &sync.Mutex = sync.new_mutex()
		guards map[u64]&DarwinNavGuard
	}

	const g_darwin_registry = &DarwinGuardRegistry{
		mu: sync.new_mutex()
	}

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
		// view_id is the WindowManager / BridgeContext registry id.
		view_id u64
		// closed records whether `close` has released the handle.
		closed bool
	}

	// darwin_eval_script_raw evaluates JS on a Darwin handle pointer.
	fn darwin_eval_script_raw(handle voidptr, script string) {
		if handle == unsafe { nil } || script == '' {
			return
		}
		unsafe {
			C.vulpi_darwin_eval(handle, script.str)
		}
	}

	// on_darwin_main_dispatch invokes a queued `dispatch_main` task.
	fn on_darwin_main_dispatch(data voidptr) {
		task_id := u64(data)
		run_dispatched_task(task_id)
	}

	// on_darwin_scheme_request serves `vulpi://` URIs via `ProtocolRegistry`.
	fn on_darwin_scheme_request(_ctx voidptr, task_ptr voidptr, c_uri &char) {
		unsafe {
			if task_ptr == nil || c_uri == nil {
				return
			}
			raw_uri := c_uri.vstring().clone()
			resp := resolve_protocol_uri(raw_uri) or {
				C.vulpi_darwin_scheme_fail(task_ptr, err.msg().str)
				return
			}
			csp := resp.headers['Content-Security-Policy'] or { '' }
			body_ptr := if resp.body.len > 0 { voidptr(resp.body.data) } else { nil }
			C.vulpi_darwin_scheme_reply(task_ptr, resp.status, resp.mime_type.str,
				csp.str, body_ptr, resp.body.len)
		}
	}

	// on_darwin_nav_policy enforces navigation allowlists and popup denial.
	fn on_darwin_nav_policy(user_data voidptr, c_url &char, is_popup int) int {
		unsafe {
			if user_data == nil || c_url == nil {
				return if is_popup != 0 { 0 } else { 1 }
			}
			ctx := &BridgeContext(user_data)
			target := c_url.vstring().clone()
			mut reg := g_darwin_registry
			reg.mu.lock()
			guard := reg.guards[ctx.view_id] or {
				reg.mu.unlock()
				return if is_popup != 0 { 0 } else { 1 }
			}
			reg.mu.unlock()
			if is_popup != 0 {
				return if should_allow_popup(target, guard.cfg) { 1 } else { 0 }
			}
			return if check_navigation(target, guard.cfg) { 1 } else { 0 }
		}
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
			view_id := register_window(cfg.exit_on_last_window_closed)
			limit := if cfg.max_payload_bytes > 0 {
				cfg.max_payload_bytes
			} else {
				ipc.default_max_message_bytes
			}
			bridge_ctx := &BridgeContext{
				router:                 &ipc.Router{}
				view_id:                view_id
				max_payload_bytes:      limit
				allow_subframe_origins: cfg.allow_subframe_origins.clone()
				eval_script_fn:         darwin_eval_script_raw
			}
			retain_bridge_context(view_id, bridge_ctx)
			mut reg := g_darwin_registry
			reg.mu.lock()
			reg.guards[view_id] = &DarwinNavGuard{
				cfg: cfg
			}
			reg.mu.unlock()
			debug_flag := if cfg.debug { 1 } else { 0 }
			visible_flag := if cfg.visible { 1 } else { 0 }
			exit_flag := if cfg.exit_on_last_window_closed { 1 } else { 0 }
			subframes_flag := if cfg.allow_subframe_origins.len > 0 { 1 } else { 0 }
			mut source := bridge_script()
			if cfg.allow_subframe_origins.len > 0 {
				source = 'window.__vulpi_allow_subframe__=true;\n' + source
			}
			handle := C.vulpi_darwin_create(cfg.title.str, cfg.width, cfg.height,
				source.str, bridge_handler_name.str, debug_flag, visible_flag,
				exit_flag, subframes_flag, limit, voidptr(on_darwin_script_message),
				voidptr(on_darwin_scheme_request), voidptr(on_darwin_nav_policy),
				voidptr(bridge_ctx))
			if handle == nil {
				reg.mu.lock()
				reg.guards.delete(view_id)
				reg.mu.unlock()
				release_bridge_context(view_id)
				mark_window_closed(view_id)
				return BackendError{
					message: 'webview: vulpi_darwin_create returned nil'
				}
			}
			bridge_ctx.view = handle
			mut wv := DarwinWebView{
				handle:     handle
				cfg:        cfg
				bridge_ctx: bridge_ctx
				view_id:    view_id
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

	// attach_async_queue configures a bounded worker pool for non-blocking IPC.
	pub fn (mut wv DarwinWebView) attach_async_queue(mut queue ipc.DispatchQueue) {
		if wv.bridge_ctx == unsafe { nil } {
			return
		}
		wv.bridge_ctx.dispatch_queue = &queue
	}

	// on_darwin_script_message is the shim callback for script messages.
	//
	// Receives the real per-frame `origin` extracted from
	// `message.frameInfo.securityOrigin`, enforces payload limits and origin
	// verification, and dispatches through `handle_bridge_context_message`.
	fn on_darwin_script_message(user_data voidptr, c_text &char, c_origin &char) {
		unsafe {
			if user_data == nil || c_text == nil {
				return
			}
			ctx := &BridgeContext(user_data)
			if ctx == nil || !ctx.enabled || ctx.view == nil {
				return
			}
			raw := c_text.vstring().clone()
			sender_origin := if c_origin != nil {
				c_origin.vstring().clone()
			} else {
				''
			}
			script := handle_bridge_context_message(ctx, raw, sender_origin)
			if script == '' {
				return
			}
			C.vulpi_darwin_eval(ctx.view, script.str)
		}
	}

	// navigate loads `url` in the web view. Main thread only.
	pub fn (wv DarwinWebView) navigate(url string) ! {
		validate_url(url)!
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: navigate called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_navigate(wv.handle, url.str)
		}
	}

	// load_html loads raw HTML with `vulpi://app/` base URL. Main thread only.
	pub fn (wv DarwinWebView) load_html(html string) ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: load_html called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_load_html(wv.handle, html.str)
		}
	}

	// eval evaluates `js` in the current page. Main thread only.
	pub fn (wv DarwinWebView) eval(js string) ! {
		if js.len == 0 {
			return InvalidConfigError{
				message: 'webview: eval requires a non-empty script'
			}
		}
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: eval called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_eval(wv.handle, js.str)
		}
	}

	// on_darwin_eval_ready forwards `vulpi_darwin_eval_result` to the EvalTask registry.
	fn on_darwin_eval_ready(eval_id u64, c_result &char, c_err &char) {
		unsafe {
			res := if c_result != nil { c_result.vstring().clone() } else { '' }
			err_msg := if c_err != nil { c_err.vstring().clone() } else { '' }
			complete_eval_task(eval_id, res, err_msg)
		}
	}

	// eval_result evaluates `js` and delivers the result or error to `cb`.
	pub fn (wv DarwinWebView) eval_result(js string, cb EvalCallback) ! {
		if js.len == 0 {
			return InvalidConfigError{
				message: 'webview: eval_result requires a non-empty script'
			}
		}
		if cb == unsafe { nil } {
			return InvalidConfigError{
				message: 'webview: eval_result requires a non-nil callback'
			}
		}
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: eval_result called on a closed webview'
			}
		}
		eval_id := enqueue_eval_task(cb)
		unsafe {
			C.vulpi_darwin_eval_result(wv.handle, js.str,
				voidptr(on_darwin_eval_ready), eval_id)
		}
	}

	// emit pushes a native-to-JS event via `window.__vulpi__.emit`.
	pub fn (wv DarwinWebView) emit(event string, payload_json string) ! {
		wv.eval(bridge_emit_script(event, payload_json))!
	}

	// set_title sets the NSWindow title. Main thread only.
	pub fn (wv DarwinWebView) set_title(title string) ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: set_title called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_set_title(wv.handle, title.str)
		}
	}

	// show displays the NSWindow. Main thread only.
	pub fn (wv DarwinWebView) show() ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: show called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_show(wv.handle)
		}
	}

	// hide hides the NSWindow. Main thread only.
	pub fn (wv DarwinWebView) hide() ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: hide called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_hide(wv.handle)
		}
	}

	// focus activates and focuses the NSWindow. Main thread only.
	pub fn (wv DarwinWebView) focus() ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: focus called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_darwin_focus(wv.handle)
		}
	}

	// close destroys the shim handle, clears the BridgeContext registry
	// entry, and stops the run loop only on the last window. Idempotent.
	pub fn (mut wv DarwinWebView) close() {
		if wv.closed {
			return
		}
		wv.closed = true
		if wv.bridge_ctx != unsafe { nil } {
			wv.bridge_ctx.enabled = false
		}
		mut reg := unsafe { g_darwin_registry }
		reg.mu.lock()
		reg.guards.delete(wv.view_id)
		reg.mu.unlock()
		release_bridge_context(wv.view_id)
		unsafe {
			if wv.handle != nil {
				C.vulpi_darwin_destroy(wv.handle)
			}
		}
		wv.handle = unsafe { nil }
		mark_window_closed(wv.view_id)
	}

	// run runs the NSApplication run loop. It blocks until the last window
	// closes (`exit_on_last_window_closed`) and must be called on the main thread.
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
