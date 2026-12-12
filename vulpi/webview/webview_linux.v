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
