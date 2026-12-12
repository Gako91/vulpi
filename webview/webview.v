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
//
// JS bridge (see bridge_script_source):
//   - Injected at document start, it defines `window.__vulpi__` with
//     `invoke(command, args)`, `listen(event, callback)`, and
//     `emit(event, payload)`. `invoke` posts one JSON message through
//     `window.webkit.messageHandlers.vulpi`, the WebKitGTK script
//     message handler registered by the Linux backend.
//   - Wire format: every message is a JSON object
//     `{"id": "...", "command": "...", "payload": "..."}`. The `id`
//     correlates a response with its request, `command` names the
//     native handler, and `payload` is the string payload. This matches
//     `vulpi.ipc.Message` (`id` / `command` / `payload`).
//   - Native side: on Linux the backend connects the
//     WebKitUserContentManager `script-message-received::vulpi`
//     signal (see webview_linux.v). The callback reads the JSON text
//     from the signal's WebKitJavascriptResult, then calls
//     `handle_bridge_message` in bridge.v, which parses it, checks
//     `vulpi.capabilities.PermissionSet.check` for the message
//     `command`, window, and origin, and only then calls
//     `Router.dispatch` in `vulpi.ipc`. A message whose capability
//     check fails is never dispatched; the bridge itself grants no
//     capability. Until `LinuxWebView.attach_bridge` supplies a
//     router, posted messages are dropped by a safe no-op.
//   - Response: the native side settles the pending `invoke` promise
//     by evaluating `window.__vulpi__._resolve(id, result)` (or
//     `_reject(id, message)`) built by `bridge_response_script`.
module webview

import os

// Config configures a WebView created by `create`. Pass it explicitly
// or use V trailing-struct arguments such as `create(title: 'My app')`.
@[params]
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

// bridge_script_source is the JavaScript injected at document start by the
// Linux backend. It defines `window.__vulpi__`:
//
//   - `invoke(command, args)` builds a message
//     `{"id": "...", "command": "...", "payload": "..."}`, posts its
//     JSON text through `window.webkit.messageHandlers.vulpi`, and
//     returns a Promise for the native result. A non-string `args`
//     value is encoded with `JSON.stringify`; a string `args` is used
//     as the payload unchanged. It throws when the handler is
//     unavailable. `_resolve(id, result)` and `_reject(id, message)`
//     are the native response entry points: they settle the pending
//     promise for `id` and report whether one was pending.
//   - `listen(event, callback)` registers a local listener and returns
//     a cleanup function that removes exactly that registration.
//   - `emit(event, payload)` is a local stub: it synchronously calls
//     the listeners registered for `event` and returns how many ran.
//     Native-to-JS event delivery is not wired yet.
//
// The script never evaluates arbitrary code: it contains no dynamic
// code execution and only posts the fixed-shape JSON message above.
// Native dispatch (the `Router` in `vulpi.ipc`) must be gated by a
// capability check before any command runs; see the module docs.
pub const bridge_script_source = '(function () {
  "use strict";
  if (window.__vulpi__) {
    return;
  }
  var nextId = 0;
  var listeners = Object.create(null);
  var pending = Object.create(null);
  function invoke(command, args) {
    if (typeof command !== "string" || command.length === 0) {
      throw new TypeError("vulpi: invoke requires a non-empty command string");
    }
    nextId += 1;
    var id = "vulpi-" + Date.now().toString(36) + "-" + nextId.toString(36);
    var payload = typeof args === "string" ? args : JSON.stringify(args === undefined ? null : args);
    var message = { id: id, command: command, payload: payload };
    var handlers = window.webkit && window.webkit.messageHandlers;
    var handler = handlers && handlers.vulpi;
    if (!handler || typeof handler.postMessage !== "function") {
      throw new Error("vulpi: vulpi message handler is not available");
    }
    var promise = new Promise(function (resolve, reject) {
      pending[id] = { resolve: resolve, reject: reject };
    });
    try {
      handler.postMessage(JSON.stringify(message));
    } catch (err) {
      delete pending[id];
      throw err;
    }
    return promise;
  }
  function _resolve(id, result) {
    var entry = pending[id];
    if (!entry) {
      return false;
    }
    delete pending[id];
    entry.resolve(result);
    return true;
  }
  function _reject(id, message) {
    var entry = pending[id];
    if (!entry) {
      return false;
    }
    delete pending[id];
    entry.reject(new Error(String(message)));
    return true;
  }
  function listen(event, callback) {
    if (typeof event !== "string" || event.length === 0) {
      throw new TypeError("vulpi: listen requires a non-empty event string");
    }
    if (typeof callback !== "function") {
      throw new TypeError("vulpi: listen requires a callback function");
    }
    if (!listeners[event]) {
      listeners[event] = [];
    }
    listeners[event].push(callback);
    var active = true;
    return function cleanup() {
      if (!active) {
        return;
      }
      active = false;
      var list = listeners[event] || [];
      var index = list.indexOf(callback);
      if (index >= 0) {
        list.splice(index, 1);
      }
      if (list.length === 0) {
        delete listeners[event];
      }
    };
  }
  function emit(event, payload) {
    var list = (listeners[event] || []).slice();
    for (var i = 0; i < list.length; i += 1) {
      list[i](payload);
    }
    return list.length;
  }
  window.__vulpi__ = Object.freeze({ invoke: invoke, listen: listen, emit: emit, _resolve: _resolve, _reject: _reject });
})();
'

// bridge_handler_name is the script message handler name registered
// for the JS bridge. JS posts through
// `window.webkit.messageHandlers.vulpi`, matching this name.
pub const bridge_handler_name = 'vulpi'

// bridge_script returns bridge_script_source, the document-start JS bridge.
// It is the single source for the script the Linux backend injects,
// so tests and backends never carry their own copy of the JS.
pub fn bridge_script() string {
	return bridge_script_source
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
// using the platform backend. Use `create(title: 'My app', url: 'about:blank')`
// or `create(Config{...})`; omitted fields retain their defaults.
//
// On unsupported platforms it returns UnsupportedError. On Linux with
// no display it returns NoDisplayError before any GTK call, so it is
// safe to call from headless processes, CI, and tests.
pub fn create(cfg Config) !WebView {
	cfg.validate()!
	return create_backend(cfg)
}
