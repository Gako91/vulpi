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

import sync
import vulpi.capabilities
import vulpi.ipc

// LinuxNavGuard holds pinned navigation policy config for one LinuxWebView.
@[heap]
struct LinuxNavGuard {
	cfg Config
}

// LinuxGuardRegistry pins per-view navigation guards and scheme registration.
@[heap]
struct LinuxGuardRegistry {
mut:
	mu                &sync.Mutex = sync.new_mutex()
	scheme_registered bool
	guards            map[u64]&LinuxNavGuard
}

const g_linux_registry = &LinuxGuardRegistry{
	mu: sync.new_mutex()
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
	// manager is the borrowed WebKitUserContentManager handle.
	manager voidptr
	// cfg is the validated configuration used at creation.
	cfg Config
	// bridge_ctx is the heap bridge state kept as signal user_data.
	bridge_ctx &BridgeContext
	// view_id is the WindowManager / BridgeContext registry id.
	view_id u64
	// signal_handler_id is the GLib signal id for script-message-received.
	signal_handler_id u64
	// policy_handler_id is the GLib signal id for decide-policy.
	policy_handler_id u64
	// delete_handler_id is the GLib signal id for delete-event.
	delete_handler_id u64
	// destroy_handler_id is the GLib signal id for destroy.
	destroy_handler_id u64
	// closed records whether `close` has released the window.
	closed bool
}

// linux_eval_script_raw evaluates a raw JS script on a WebKitWebView pointer.
fn linux_eval_script_raw(view voidptr, script string) {
	if view == unsafe { nil } || script == '' {
		return
	}
	unsafe {
		C.webkit_web_view_evaluate_javascript(view, script.str, -1, nil, nil, nil,
			nil, nil)
	}
}

// on_linux_idle_dispatch runs one queued `dispatch_main` task on the GTK
// main loop and returns 0 (`G_SOURCE_REMOVE`) so GLib removes the idle source.
fn on_linux_idle_dispatch(data voidptr) int {
	task_id := u64(data)
	run_dispatched_task(task_id)
	return 0
}

// ensure_linux_protocol_registered registers the `vulpi://` custom URI scheme
// once on the default `WebKitWebContext` and marks it secure & CORS-enabled.
fn ensure_linux_protocol_registered() {
	mut reg := unsafe { g_linux_registry }
	reg.mu.lock()
	if reg.scheme_registered {
		reg.mu.unlock()
		return
	}
	unsafe {
		ctx := C.webkit_web_context_get_default()
		if ctx == nil {
			reg.mu.unlock()
			return
		}
		reg.scheme_registered = true
		reg.mu.unlock()
		C.webkit_web_context_register_uri_scheme(ctx, c'vulpi',
			voidptr(on_linux_uri_scheme), nil, nil)
		sec := C.webkit_web_context_get_security_manager(ctx)
		if sec != nil {
			C.webkit_security_manager_register_uri_scheme_as_secure(sec, c'vulpi')
			C.webkit_security_manager_register_uri_scheme_as_cors_enabled(sec, c'vulpi')
		}
	}
}

// on_linux_uri_scheme handles `vulpi://` requests through `ProtocolRegistry`.
fn on_linux_uri_scheme(request voidptr, _user_data voidptr) {
	unsafe {
		if request == nil {
			return
		}
		c_uri := C.webkit_uri_scheme_request_get_uri(request)
		if c_uri == nil {
			return
		}
		raw_uri := c_uri.vstring().clone()
		resp := resolve_protocol_uri(raw_uri) or {
			quark := C.g_quark_from_static_string(c'vulpi-protocol')
			gerr := C.g_error_new_literal(quark, 400, err.msg().str)
			C.webkit_uri_scheme_request_finish_error(request, gerr)
			C.g_error_free(gerr)
			return
		}
		body_len := resp.body.len
		mut stream := voidptr(nil)
		if body_len > 0 {
			buf := C.g_malloc(u64(body_len))
			if buf == nil {
				quark := C.g_quark_from_static_string(c'vulpi-protocol')
				gerr := C.g_error_new_literal(quark, 500, c'out of memory')
				C.webkit_uri_scheme_request_finish_error(request, gerr)
				C.g_error_free(gerr)
				return
			}
			C.memcpy(buf, resp.body.data, u64(body_len))
			stream = C.g_memory_input_stream_new_from_data(buf, i64(body_len),
				voidptr(C.g_free))
		} else {
			stream = C.g_memory_input_stream_new_from_data(nil, 0, nil)
		}
		if stream == nil {
			quark := C.g_quark_from_static_string(c'vulpi-protocol')
			gerr := C.g_error_new_literal(quark, 500, c'failed to create response stream')
			C.webkit_uri_scheme_request_finish_error(request, gerr)
			C.g_error_free(gerr)
			return
		}
		scheme_resp := C.webkit_uri_scheme_response_new(stream, i64(body_len))
		if scheme_resp == nil {
			C.g_object_unref(stream)
			quark := C.g_quark_from_static_string(c'vulpi-protocol')
			gerr := C.g_error_new_literal(quark, 500, c'failed to create scheme response')
			C.webkit_uri_scheme_request_finish_error(request, gerr)
			C.g_error_free(gerr)
			return
		}
		C.webkit_uri_scheme_response_set_status(scheme_resp, u32(resp.status),
			resp.reason.str)
		C.webkit_uri_scheme_response_set_content_type(scheme_resp, resp.mime_type.str)
		headers := C.soup_message_headers_new(1) // 1 = SOUP_MESSAGE_HEADERS_RESPONSE
		if headers != nil {
			for k, v in resp.headers {
				C.soup_message_headers_append(headers, k.str, v.str)
			}
			C.webkit_uri_scheme_response_set_http_headers(scheme_resp, headers)
		}
		C.webkit_uri_scheme_request_finish_with_response(request, scheme_resp)
		C.g_object_unref(scheme_resp)
		C.g_object_unref(stream)
	}
}

// on_linux_decide_policy enforces navigation allowlist and denies external popups.
fn on_linux_decide_policy(_web_view voidptr, decision voidptr, decision_type int, user_data voidptr) bool {
	unsafe {
		if decision == nil {
			return false
		}
		view_id := u64(user_data)
		mut reg := g_linux_registry
		reg.mu.lock()
		guard := reg.guards[view_id] or {
			reg.mu.unlock()
			return false
		}
		reg.mu.unlock()
		// 0 = WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION
		// 1 = WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION
		if decision_type == 1 {
			action := C.webkit_navigation_policy_decision_get_navigation_action(decision)
			mut target := ''
			if action != nil {
				req := C.webkit_navigation_action_get_request(action)
				if req != nil {
					c_uri := C.webkit_uri_request_get_uri(req)
					if c_uri != nil {
						target = c_uri.vstring().clone()
					}
				}
			}
			if !should_allow_popup(target, guard.cfg) {
				C.webkit_policy_decision_ignore(decision)
				return true
			}
			return false
		}
		if decision_type == 0 {
			action := C.webkit_navigation_policy_decision_get_navigation_action(decision)
			if action == nil {
				return false
			}
			req := C.webkit_navigation_action_get_request(action)
			if req == nil {
				return false
			}
			c_uri := C.webkit_uri_request_get_uri(req)
			if c_uri == nil {
				return false
			}
			target := c_uri.vstring().clone()
			if !check_navigation(target, guard.cfg) {
				C.webkit_policy_decision_ignore(decision)
				return true
			}
		}
		return false
	}
}

// on_linux_delete_event handles window manager close (`delete-event`) and
// quits the GTK main loop only when the last open window closes and
// `exit_on_last_window_closed` is enabled.
fn on_linux_delete_event(_widget voidptr, _event voidptr, user_data voidptr) bool {
	view_id := u64(user_data)
	mut reg := unsafe { g_linux_registry }
	reg.mu.lock()
	reg.guards.delete(view_id)
	reg.mu.unlock()
	release_bridge_context(view_id)
	if mark_window_closed(view_id) {
		unsafe {
			if C.gtk_main_level() > 0 {
				C.gtk_main_quit()
			}
		}
	}
	return false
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
		ensure_linux_protocol_registered()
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
		settings := C.webkit_web_view_get_settings(view)
		if settings != nil {
			C.webkit_settings_set_enable_developer_extras(settings, cfg.debug)
		}
		view_id := register_window(cfg.exit_on_last_window_closed)
		limit := if cfg.max_payload_bytes > 0 {
			cfg.max_payload_bytes
		} else {
			ipc.default_max_message_bytes
		}
		bridge_ctx := &BridgeContext{
			view:                   view
			router:                 &ipc.Router{}
			view_id:                view_id
			max_payload_bytes:      limit
			allow_subframe_origins: cfg.allow_subframe_origins.clone()
			eval_script_fn:         linux_eval_script_raw
		}
		retain_bridge_context(view_id, bridge_ctx)
		manager, signal_id := install_bridge(view, bridge_ctx, cfg) or {
			release_bridge_context(view_id)
			mark_window_closed(view_id)
			C.gtk_widget_destroy(window)
			return err
		}
		mut reg := g_linux_registry
		reg.mu.lock()
		reg.guards[view_id] = &LinuxNavGuard{
			cfg: cfg
		}
		reg.mu.unlock()
		policy_id := C.g_signal_connect_data(view, c'decide-policy',
			voidptr(on_linux_decide_policy), voidptr(view_id), nil, 0)
		delete_id := C.g_signal_connect_data(window, c'delete-event',
			voidptr(on_linux_delete_event), voidptr(view_id), nil, 0)
		C.gtk_window_set_title(window, cfg.title.str)
		C.gtk_window_set_default_size(window, cfg.width, cfg.height)
		C.vulpi_gtk_menu_layout(window, view)
		destroy_id := C.g_signal_connect_data(window, c'destroy',
			voidptr(on_linux_window_destroy), voidptr(bridge_ctx), nil, 0)
		if cfg.visible {
			C.gtk_widget_show_all(window)
		}
		mut wv := LinuxWebView{
			window:             window
			view:               view
			manager:            manager
			cfg:                cfg
			bridge_ctx:         bridge_ctx
			view_id:            view_id
			signal_handler_id:  signal_id
			policy_handler_id:  policy_id
			delete_handler_id:  delete_id
			destroy_handler_id: destroy_id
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

// on_linux_window_destroy invalidates the borrowed handles and wakes
// the GTK main loop when a user closes the window.
fn on_linux_window_destroy(_window voidptr, user_data voidptr) {
	unsafe {
		if user_data != nil {
			mut ctx := &BridgeContext(user_data)
			ctx.native_closed = true
			ctx.enabled = false
		}
		if C.gtk_main_level() > 0 {
			C.gtk_main_quit()
		}
	}
}

// attach_bridge supplies the IPC router and capability set used to
// dispatch bridge messages from this view.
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

// attach_async_queue configures a bounded worker pool for non-blocking
// IPC execution on this view.
pub fn (mut wv LinuxWebView) attach_async_queue(mut queue ipc.DispatchQueue) {
	if wv.bridge_ctx == unsafe { nil } {
		return
	}
	wv.bridge_ctx.dispatch_queue = &queue
}

// on_script_message_received is the native callback for the
// WebKitUserContentManager `script-message-received::vulpi` signal.
//
// Reads the real sender URI from WebKitWebView (`webkit_web_view_get_uri`),
// verifies per-message origin and payload cap, and dispatches through
// `handle_bridge_context_message`. Main thread only.
fn on_script_message_received(_manager voidptr, js_result voidptr, user_data voidptr) {
	unsafe {
		if js_result == nil || user_data == nil {
			return
		}
		ctx := &BridgeContext(user_data)
		if ctx == nil || !ctx.enabled || ctx.native_closed || ctx.view == nil {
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
		raw := c_text.vstring().clone()
		C.g_free(voidptr(c_text))
		mut sender_origin := ''
		c_uri := C.webkit_web_view_get_uri(ctx.view)
		if c_uri != nil {
			sender_origin = extract_origin(c_uri.vstring().clone())
		}
		script := handle_bridge_context_message(ctx, raw, sender_origin)
		if script == '' {
			return
		}
		C.webkit_web_view_evaluate_javascript(ctx.view, script.str, -1, nil, nil,
			nil, nil, nil)
	}
}

// install_bridge connects `script-message-received::vulpi`, registers the
// handler, and injects `bridge_script_source` (top-frame only by default).
fn install_bridge(view voidptr, ctx &BridgeContext, cfg Config) !(voidptr, u64) {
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
			C.g_signal_handler_disconnect(manager, handler_id)
			return BackendError{
				message: 'webview: failed to register script message handler "${bridge_handler_name}"'
			}
		}
		// 1 = WEBKIT_USER_CONTENT_INJECT_TOP_FRAME (default),
		// 0 = WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES (opt-in subframes).
		injected_frames := if cfg.allow_subframe_origins.len == 0 { 1 } else { 0 }
		mut source := bridge_script()
		if cfg.allow_subframe_origins.len > 0 {
			source = 'window.__vulpi_allow_subframe__=true;\n' + source
		}
		script := C.webkit_user_script_new(source.str, injected_frames, 0, nil, nil)
		if script == nil {
			C.webkit_user_content_manager_unregister_script_message_handler(manager,
				bridge_handler_name.str)
			C.g_signal_handler_disconnect(manager, handler_id)
			return BackendError{
				message: 'webview: webkit_user_script_new returned nil for the bridge script'
			}
		}
		C.webkit_user_content_manager_add_script(manager, script)
		C.webkit_user_script_unref(script)
		return manager, handler_id
	}
}

// navigate loads `url` in the web view. Main thread only.
pub fn (wv LinuxWebView) navigate(url string) ! {
	validate_url(url)!
	assert_main_thread()!
	if wv.closed || wv.view == nil || (wv.bridge_ctx != unsafe { nil } && wv.bridge_ctx.native_closed) {
		return BackendError{
			message: 'webview: navigate called on a closed webview'
		}
	}
	unsafe {
		C.webkit_web_view_load_uri(wv.view, url.str)
	}
}

// load_html loads raw HTML directly with `vulpi://app/` base URI. Main thread only.
pub fn (wv LinuxWebView) load_html(html string) ! {
	assert_main_thread()!
	if wv.closed || wv.view == nil {
		return BackendError{
			message: 'webview: load_html called on a closed webview'
		}
	}
	unsafe {
		C.webkit_web_view_load_html(wv.view, html.str, c'vulpi://app/')
	}
}

// eval evaluates `js` in the current page. Main thread only.
pub fn (wv LinuxWebView) eval(js string) ! {
	if js.len == 0 {
		return InvalidConfigError{
			message: 'webview: eval requires a non-empty script'
		}
	}
	assert_main_thread()!
	if wv.closed || wv.view == nil || (wv.bridge_ctx != unsafe { nil } && wv.bridge_ctx.native_closed) {
		return BackendError{
			message: 'webview: eval called on a closed webview'
		}
	}
	unsafe {
		C.webkit_web_view_evaluate_javascript(wv.view, js.str, -1, nil, nil, nil,
			nil, nil)
	}
}

// on_linux_eval_ready completes `eval_result` from WebKitGTK's async callback.
fn on_linux_eval_ready(source_object voidptr, res voidptr, user_data voidptr) {
	eval_id := u64(user_data)
	unsafe {
		mut gerr := voidptr(nil)
		jsc_val := C.webkit_web_view_evaluate_javascript_finish(source_object, res, &gerr)
		if gerr != nil {
			C.g_error_free(gerr)
			complete_eval_task(eval_id, '', 'webview: eval_result failed')
			return
		}
		if jsc_val == nil {
			complete_eval_task(eval_id, '', '')
			return
		}
		c_str := C.jsc_value_to_string(jsc_val)
		mut out := ''
		if c_str != nil {
			out = c_str.vstring().clone()
			C.g_free(voidptr(c_str))
		}
		C.g_object_unref(jsc_val)
		complete_eval_task(eval_id, out, '')
	}
}

// eval_result evaluates `js` and delivers the serialized string result to `cb`.
pub fn (wv LinuxWebView) eval_result(js string, cb EvalCallback) ! {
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
	if wv.closed || wv.view == nil {
		return BackendError{
			message: 'webview: eval_result called on a closed webview'
		}
	}
	eval_id := enqueue_eval_task(cb)
	unsafe {
		C.webkit_web_view_evaluate_javascript(wv.view, js.str, -1, nil, nil, nil,
			voidptr(on_linux_eval_ready), voidptr(eval_id))
	}
}

// emit pushes a native-to-JS event via `window.__vulpi__.emit`.
pub fn (wv LinuxWebView) emit(event string, payload_json string) ! {
	wv.eval(bridge_emit_script(event, payload_json))!
}

// set_title sets the GTK window title. Main thread only.
pub fn (wv LinuxWebView) set_title(title string) ! {
	assert_main_thread()!
	if wv.closed || wv.window == nil || (wv.bridge_ctx != unsafe { nil } && wv.bridge_ctx.native_closed) {
		return BackendError{
			message: 'webview: set_title called on a closed webview'
		}
	}
	unsafe {
		C.gtk_window_set_title(wv.window, title.str)
	}
}

// show shows the GTK window. Main thread only.
pub fn (wv LinuxWebView) show() ! {
	assert_main_thread()!
	if wv.closed || wv.window == nil {
		return BackendError{
			message: 'webview: show called on a closed webview'
		}
	}
	unsafe {
		C.gtk_widget_show_all(wv.window)
	}
}

// hide hides the GTK window. Main thread only.
pub fn (wv LinuxWebView) hide() ! {
	assert_main_thread()!
	if wv.closed || wv.window == nil {
		return BackendError{
			message: 'webview: hide called on a closed webview'
		}
	}
	unsafe {
		C.gtk_widget_hide(wv.window)
	}
}

// focus raises and focuses the GTK window. Main thread only.
pub fn (wv LinuxWebView) focus() ! {
	assert_main_thread()!
	if wv.closed || wv.window == nil {
		return BackendError{
			message: 'webview: focus called on a closed webview'
		}
	}
	unsafe {
		C.gtk_window_present(wv.window)
	}
}

// close disconnects native signals, unregisters the script handler,
// releases the BridgeContext from the GC pin registry, destroys the GTK
// window, and quits the GTK main loop only when the last window closes
// and `exit_on_last_window_closed` is enabled. Idempotent. Main thread only.
pub fn (mut wv LinuxWebView) close() {
	if wv.closed {
		return
	}
	wv.closed = true
	native_closed := wv.bridge_ctx != unsafe { nil } && wv.bridge_ctx.native_closed
	if wv.bridge_ctx != unsafe { nil } {
		wv.bridge_ctx.enabled = false
	}
	if !native_closed {
		unsafe {
			if wv.manager != nil {
				if wv.signal_handler_id != 0 {
					C.g_signal_handler_disconnect(wv.manager, wv.signal_handler_id)
				}
				C.webkit_user_content_manager_unregister_script_message_handler(wv.manager,
					bridge_handler_name.str)
			}
			if wv.view != nil && wv.policy_handler_id != 0 {
				C.g_signal_handler_disconnect(wv.view, wv.policy_handler_id)
			}
			if wv.window != nil && wv.delete_handler_id != 0 {
				C.g_signal_handler_disconnect(wv.window, wv.delete_handler_id)
			}
			if wv.window != nil && wv.destroy_handler_id != 0 {
				C.g_signal_handler_disconnect(wv.window, wv.destroy_handler_id)
			}
		}
	}
	mut reg := unsafe { g_linux_registry }
	reg.mu.lock()
	reg.guards.delete(wv.view_id)
	reg.mu.unlock()
	release_bridge_context(wv.view_id)
	unsafe {
		if wv.window != nil && !native_closed {
			C.gtk_widget_destroy(wv.window)
		}
	}
	wv.window = unsafe { nil }
	wv.view = unsafe { nil }
	wv.manager = unsafe { nil }
	wv.signal_handler_id = 0
	wv.policy_handler_id = 0
	wv.delete_handler_id = 0
	wv.destroy_handler_id = 0
	if mark_window_closed(wv.view_id) {
		unsafe {
			if C.gtk_main_level() > 0 {
				C.gtk_main_quit()
			}
		}
	}
}

// run runs the GTK main loop. It blocks until the last window closes
// (`exit_on_last_window_closed`) and must be called on the main thread.
// It is not called by `create`, so headless callers and tests never
// enter the GUI loop implicitly.
pub fn (wv &LinuxWebView) run() {
	if wv.closed || wv.window == nil || (wv.bridge_ctx != unsafe { nil } && wv.bridge_ctx.native_closed) {
		return
	}
	unsafe {
		C.gtk_main()
	}
}

// run_tray starts the opt-in tray event loop for an existing webview.
// The tray owns its resources only while this call blocks; the webview
// remains owned by V and is closed on successful return.
fn (mut wv LinuxWebView) run_tray(cfg TrayConfig) ! {
	if wv.closed || wv.window == nil {
		return BackendError{
			message: 'webview: cannot run tray on a closed webview'
		}
	}
	unsafe {
		if wv.window != nil && wv.delete_handler_id != 0 {
			C.g_signal_handler_disconnect(wv.window, wv.delete_handler_id)
			wv.delete_handler_id = 0
		}
	}
	result := unsafe { C.vulpi_linux_run_tray(wv.window, cfg.icon_name.str, cfg.tooltip.str) }
	if result == 0 {
		unsafe {
			if wv.window != nil && wv.delete_handler_id == 0 {
				wv.delete_handler_id = C.g_signal_connect_data(wv.window, c'delete-event',
					voidptr(on_linux_delete_event), voidptr(wv.view_id), nil, 0)
			}
		}
		return BackendError{
			message: 'webview: could not create tray (missing themed icon, session bus setup failure, or active GTK main loop)'
		}
	}
	if result == 2 {
		// The native window was destroyed during the loop. Do not destroy
		// its released handle again, but still clean up bridge/window state.
		wv.closed = true
		if wv.bridge_ctx != unsafe { nil } {
			wv.bridge_ctx.enabled = false
		}
		mut reg := unsafe { g_linux_registry }
		reg.mu.lock()
		reg.guards.delete(wv.view_id)
		reg.mu.unlock()
		release_bridge_context(wv.view_id)
		mark_window_closed(wv.view_id)
		wv.window = unsafe { nil }
		wv.view = unsafe { nil }
		wv.manager = unsafe { nil }
		wv.signal_handler_id = 0
		wv.policy_handler_id = 0
		wv.delete_handler_id = 0
		return
	}
	wv.close()
}
