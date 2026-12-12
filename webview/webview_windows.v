// Windows backend for vulpi.webview using WebView2.
//
// Thread affinity: all methods must run on the main thread, the thread
// that created the view. Ownership: WindowsWebView owns the opaque shim
// handle; `close` destroys it exactly once.
module webview

import sync
import vulpi.capabilities
import vulpi.ipc

$if windows {
	// webview2_adapter_script maps the WebKit handler name onto
	// window.chrome.webview.postMessage (ADR 0007).
	const webview2_adapter_script = 'window.webkit={messageHandlers:{vulpi:{postMessage:s=>window.chrome.webview.postMessage(s)}}};'

	// WindowsNavGuard holds pinned navigation policy config per view ID.
	@[heap]
	struct WindowsNavGuard {
		cfg Config
	}

	@[heap]
	struct WindowsGuardRegistry {
	mut:
		mu     &sync.Mutex = sync.new_mutex()
		guards map[u64]&WindowsNavGuard
	}

	const g_windows_registry = &WindowsGuardRegistry{
		mu: sync.new_mutex()
	}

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
		// view_id is the WindowManager / BridgeContext registry id.
		view_id u64
		// closed records whether `close` has released the handle.
		closed bool
	}

	// windows_eval_script_raw evaluates JS on a Windows handle pointer.
	fn windows_eval_script_raw(handle voidptr, script string) {
		if handle == unsafe { nil } || script == '' {
			return
		}
		unsafe {
			C.vulpi_wv2_eval(handle, script.str)
		}
	}

	// on_windows_main_dispatch invokes one queued `dispatch_main` task.
	fn on_windows_main_dispatch(data voidptr) {
		task_id := u64(data)
		run_dispatched_task(task_id)
	}

	// on_windows_scheme_request serves `vulpi://` URIs via `ProtocolRegistry`.
	fn on_windows_scheme_request(_ctx voidptr, req_ctx voidptr, c_uri &char) {
		unsafe {
			if req_ctx == nil || c_uri == nil {
				return
			}
			raw_uri := c_uri.vstring().clone()
			resp := resolve_protocol_uri(raw_uri) or {
				msg := err.msg().bytes()
				C.vulpi_wv2_scheme_reply(req_ctx, 400, c'Bad Request',
					c'text/plain; charset=utf-8', c'', voidptr(msg.data), msg.len)
				return
			}
			csp := resp.headers['Content-Security-Policy'] or { '' }
			body_ptr := if resp.body.len > 0 { voidptr(resp.body.data) } else { nil }
			C.vulpi_wv2_scheme_reply(req_ctx, resp.status, resp.reason.str,
				resp.mime_type.str, csp.str, body_ptr, resp.body.len)
		}
	}

	// on_windows_nav_policy enforces navigation allowlists and popup denial.
	fn on_windows_nav_policy(user_data voidptr, c_url &char, is_popup int) int {
		unsafe {
			if user_data == nil || c_url == nil {
				return if is_popup != 0 { 0 } else { 1 }
			}
			ctx := &BridgeContext(user_data)
			target := c_url.vstring().clone()
			mut reg := g_windows_registry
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

	// create_backend creates a WindowsWebView or returns a typed error.
	fn create_backend(cfg Config) !WebView {
		C.vulpi_wv2_init_dispatcher()
		return new_windows_webview(cfg)!
	}

	// new_windows_webview builds the window via the synchronous shim create.
	fn new_windows_webview(cfg Config) !WindowsWebView {
		unsafe {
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
				eval_script_fn:         windows_eval_script_raw
			}
			retain_bridge_context(view_id, bridge_ctx)
			mut reg := g_windows_registry
			reg.mu.lock()
			reg.guards[view_id] = &WindowsNavGuard{
				cfg: cfg
			}
			reg.mu.unlock()
			debug_flag := if cfg.debug { 1 } else { 0 }
			visible_flag := if cfg.visible { 1 } else { 0 }
			exit_flag := if cfg.exit_on_last_window_closed { 1 } else { 0 }
			mut combined_script := webview2_adapter_script + '\n'
			if cfg.allow_subframe_origins.len > 0 {
				combined_script += 'window.__vulpi_allow_subframe__=true;\n'
			}
			combined_script += bridge_script()
			mut hresult := i32(0)
			handle := C.vulpi_wv2_create(cfg.title.str, cfg.width, cfg.height,
				combined_script.str, cfg.user_data_folder.str, cfg.app_id.str,
				debug_flag, visible_flag, exit_flag, limit,
				voidptr(on_windows_script_message),
				voidptr(on_windows_scheme_request), voidptr(on_windows_nav_policy),
				voidptr(bridge_ctx), 10000, &hresult)
			if handle == nil {
				reg.mu.lock()
				reg.guards.delete(view_id)
				reg.mu.unlock()
				release_bridge_context(view_id)
				mark_window_closed(view_id)
				return BackendError{
					message: 'webview: vulpi_wv2_create failed (HRESULT ${hresult})'
				}
			}
			bridge_ctx.view = handle
			mut wv := WindowsWebView{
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

	// attach_async_queue configures a bounded worker pool for non-blocking IPC.
	pub fn (mut wv WindowsWebView) attach_async_queue(mut queue ipc.DispatchQueue) {
		if wv.bridge_ctx == unsafe { nil } {
			return
		}
		wv.bridge_ctx.dispatch_queue = &queue
	}

	// on_windows_script_message is the shim callback for WebMessages.
	//
	// Receives per-message `c_source_url` from `args->get_Source`, extracts
	// its origin, enforces payload limits and origin verification, and
	// dispatches through `handle_bridge_context_message`.
	fn on_windows_script_message(user_data voidptr, c_text &char, c_source_url &char) {
		unsafe {
			if user_data == nil || c_text == nil {
				return
			}
			ctx := &BridgeContext(user_data)
			if ctx == nil || !ctx.enabled || ctx.view == nil {
				return
			}
			raw := c_text.vstring().clone()
			sender_origin := if c_source_url != nil {
				extract_origin(c_source_url.vstring().clone())
			} else {
				''
			}
			script := handle_bridge_context_message(ctx, raw, sender_origin)
			if script == '' {
				return
			}
			C.vulpi_wv2_eval(ctx.view, script.str)
		}
	}

	// navigate loads `url` in the web view. Main thread only.
	pub fn (wv WindowsWebView) navigate(url string) ! {
		validate_url(url)!
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: navigate called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_navigate(wv.handle, url.str)
		}
	}

	// load_html loads raw HTML directly into WebView2. Main thread only.
	pub fn (wv WindowsWebView) load_html(html string) ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: load_html called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_load_html(wv.handle, html.str)
		}
	}

	// eval evaluates `js` in the current page. Main thread only.
	pub fn (wv WindowsWebView) eval(js string) ! {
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
			C.vulpi_wv2_eval(wv.handle, js.str)
		}
	}

	// on_windows_eval_ready forwards `vulpi_wv2_eval_result` to the EvalTask registry.
	fn on_windows_eval_ready(eval_id u64, c_result &char, c_err &char) {
		unsafe {
			res := if c_result != nil { c_result.vstring().clone() } else { '' }
			err_msg := if c_err != nil { c_err.vstring().clone() } else { '' }
			complete_eval_task(eval_id, res, err_msg)
		}
	}

	// eval_result evaluates `js` and delivers the result or error to `cb`.
	pub fn (wv WindowsWebView) eval_result(js string, cb EvalCallback) ! {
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
			C.vulpi_wv2_eval_result(wv.handle, js.str,
				voidptr(on_windows_eval_ready), eval_id)
		}
	}

	// emit pushes a native-to-JS event via `window.__vulpi__.emit`.
	pub fn (wv WindowsWebView) emit(event string, payload_json string) ! {
		wv.eval(bridge_emit_script(event, payload_json))!
	}

	// set_title sets the Win32 window title. Main thread only.
	pub fn (wv WindowsWebView) set_title(title string) ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: set_title called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_set_title(wv.handle, title.str)
		}
	}

	// show displays the Win32 window and WebView2 controller. Main thread only.
	pub fn (wv WindowsWebView) show() ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: show called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_show(wv.handle)
		}
	}

	// hide hides the Win32 window and WebView2 controller. Main thread only.
	pub fn (wv WindowsWebView) hide() ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: hide called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_hide(wv.handle)
		}
	}

	// focus activates and focuses the Win32 window. Main thread only.
	pub fn (wv WindowsWebView) focus() ! {
		assert_main_thread()!
		if wv.closed || wv.handle == nil {
			return BackendError{
				message: 'webview: focus called on a closed webview'
			}
		}
		unsafe {
			C.vulpi_wv2_focus(wv.handle)
		}
	}

	// close destroys the shim handle, clears the BridgeContext registry
	// entry, and quits the message loop only on the last window. Idempotent.
	pub fn (mut wv WindowsWebView) close() {
		if wv.closed {
			return
		}
		wv.closed = true
		if wv.bridge_ctx != unsafe { nil } {
			wv.bridge_ctx.enabled = false
		}
		mut reg := unsafe { g_windows_registry }
		reg.mu.lock()
		reg.guards.delete(wv.view_id)
		reg.mu.unlock()
		release_bridge_context(wv.view_id)
		unsafe {
			if wv.handle != nil {
				C.vulpi_wv2_destroy(wv.handle)
			}
		}
		wv.handle = unsafe { nil }
		mark_window_closed(wv.view_id)
	}

	// run runs the Win32 message loop. It blocks until the last window
	// closes (`exit_on_last_window_closed`) and must be called on the main thread.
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
