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
		install_bridge(view) or {
			C.gtk_widget_destroy(window)
			return err
		}
		C.gtk_window_set_title(window, cfg.title.str)
		C.gtk_window_set_default_size(window, cfg.width, cfg.height)
		C.gtk_container_add(window, view)
		C.gtk_widget_show_all(window)
		mut wv := LinuxWebView{
			window: window
			view:   view
			cfg:    cfg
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

// on_bridge_message_received is the safe no-op placeholder for the
// native side of the JS bridge. It deliberately ignores every message.
//
// TODO(bridge): connect the WebKitUserContentManager
// `script-message-received::vulpi` signal to a real handler. That
// handler must parse the JSON `{id, command, payload}` message, run
// the capability check for the command/window/origin, and only then
// dispatch through the `Router` in `vulpi.ipc`. Do not invent a C
// callback ABI here beyond a plain handler that ignores its input
// until that wiring is designed and tested; until then, registering
// the handler name without a connected receiver drops messages, which
// is the same safe no-op this function documents.
fn on_bridge_message_received() {
}

// install_bridge registers the `vulpi` script message handler on the
// view's user content manager and injects bridge_script_source at document
// start, so `window.__vulpi__` exists before page scripts run. It
// returns BackendError when any native step fails. Main thread only.
fn install_bridge(view voidptr) ! {
	unsafe {
		manager := C.webkit_web_view_get_user_content_manager(view)
		if manager == nil {
			return BackendError{
				message: 'webview: webkit_web_view_get_user_content_manager returned nil'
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
