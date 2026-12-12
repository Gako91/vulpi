// Linux C FFI declarations for vulpi.webview (WebKitGTK 4.1 / GTK 3).
//
// This file is the only place that declares C symbols. See webview.v
// for the documented FFI boundary: V-owned WebView, main-thread-only
// calls, and UTF-8 `.str` strings that native code must not retain.
//
// Flags are resolved through pkg-config when available. The compile-time
// `$pkgconfig(...)` guard probes `pkg-config --exists <name>`; when a
// package is missing the build falls back to explicit `-l` flags so the
// failure, if any, is a normal linker error, not a crash.
// Local reference pins (observed, see repo AGENTS.md): gtk+-3.0 3.24.52,
// webkit2gtk-4.1 2.54.4, V 0.5.3.
module webview

$if linux {
	$if $pkgconfig('webkit2gtk-4.1') {
		#pkgconfig --cflags --libs gtk+-3.0 webkit2gtk-4.1
	} $else $if $pkgconfig('gtk+-3.0') {
		#pkgconfig --cflags --libs gtk+-3.0
		#flag linux -lwebkit2gtk-4.1 -ljavascriptcoregtk-4.1 -lsoup-3.0
	} $else {
		#flag linux -lgtk-3 -lgdk-3 -lwebkit2gtk-4.1 -ljavascriptcoregtk-4.1
		#flag linux -lgobject-2.0 -lglib-2.0
	}
	#include <gtk/gtk.h>
	#include <webkit2/webkit2.h>
	#include "@VMODROOT/menu_linux.h"
}

// C.GtkWidget is an opaque GTK widget handle borrowed from GTK.
@[typedef]
pub struct C.GtkWidget {
}

// C.WebKitWebView is an opaque WebKitGTK web view handle borrowed from WebKitGTK.
@[typedef]
pub struct C.WebKitWebView {
}

// gtk_init_check initialises GTK only when a display can be opened.
// It returns false instead of aborting when no display is available,
// unlike gtk_init. Arguments are `&argc`/`&argv` pointers or nil.
fn C.gtk_init_check(argc voidptr, argv voidptr) bool

// gtk_window_new creates a top-level GTK window (type 0 = GTK_WINDOW_TOPLEVEL).
fn C.gtk_window_new(window_type int) voidptr

// gtk_window_set_title copies `title` (UTF-8, NUL-terminated) synchronously.
fn C.gtk_window_set_title(window voidptr, title &char)

// gtk_window_set_default_size sets the default window size in pixels.
fn C.gtk_window_set_default_size(window voidptr, width int, height int)

// gtk_container_add adds `widget` to `container`; GTK takes its own reference.
fn C.gtk_container_add(container voidptr, widget voidptr)

// gtk_widget_show_all shows `widget` and all of its children.
fn C.gtk_widget_show_all(widget voidptr)

// gtk_widget_destroy destroys `widget`; a window destroys its children.
fn C.gtk_widget_destroy(widget voidptr)

// gtk_main runs the GTK main loop on the calling (main) thread.
fn C.gtk_main()

// gtk_main_quit exits the innermost GTK main loop.
fn C.gtk_main_quit()

// webkit_web_view_new creates a WebKitWebView owned by its container.
fn C.webkit_web_view_new() voidptr

// webkit_web_view_load_uri loads `uri` (UTF-8, NUL-terminated), copied synchronously.
fn C.webkit_web_view_load_uri(web_view voidptr, uri &char)

// webkit_web_view_evaluate_javascript evaluates `script` (UTF-8).
// A length of -1 means NUL-terminated; nil callback means fire-and-forget.
fn C.webkit_web_view_evaluate_javascript(web_view voidptr, script &char, length i64, world_name voidptr, source_uri voidptr, cancellable voidptr, callback voidptr, user_data voidptr)

// C.WebKitUserContentManager is an opaque WebKitGTK user content
// manager handle borrowed from the web view that owns it.
@[typedef]
pub struct C.WebKitUserContentManager {
}

// C.WebKitUserScript is an opaque WebKitGTK user script handle.
// It is reference counted; see webkit_user_script_unref.
@[typedef]
pub struct C.WebKitUserScript {
}

// webkit_web_view_get_user_content_manager returns the user content
// manager borrowed from `web_view`; the view owns it, so callers must
// not free it.
fn C.webkit_web_view_get_user_content_manager(web_view voidptr) voidptr

// webkit_user_content_manager_register_script_message_handler
// registers a script message handler under `name` (UTF-8,
// NUL-terminated, copied synchronously). After registration, JS posts
// through `window.webkit.messageHandlers.<name>`. It returns false
// when the name is already registered.
fn C.webkit_user_content_manager_register_script_message_handler(manager voidptr, name &char) bool

// webkit_user_content_manager_add_script adds a user `script` to
// `manager`; the manager takes its own reference.
fn C.webkit_user_content_manager_add_script(manager voidptr, script voidptr)

// webkit_user_script_new creates a user script from `source` (UTF-8,
// NUL-terminated). `injected_frames` 0 means all frames and
// `injection_time` 0 means inject at document start (the WebKitGTK
// enum values). Nil allow/deny lists mean all origins.
fn C.webkit_user_script_new(source &char, injected_frames int, injection_time int, allow_list voidptr, deny_list voidptr) voidptr

// webkit_user_script_unref drops one reference to a user script.
fn C.webkit_user_script_unref(script voidptr)

// C.WebKitJavascriptResult is an opaque WebKitGTK javascript result
// handle. It is the `script-message-received` signal argument; the
// signal emission owns it, so callers must not free it.
// Header evidence: WebKitJavascriptResult.h typedefs
// `struct _WebKitJavascriptResult` and declares
// `webkit_javascript_result_get_js_value` returning `JSCValue *`.
@[typedef]
pub struct C.WebKitJavascriptResult {
}

// C.JSCValue is an opaque JavaScriptCore value handle borrowed from
// its WebKitJavascriptResult; callers must not free it.
// Header evidence: jsc/JSCValue.h declares
// `gboolean jsc_value_is_string(JSCValue *)` and
// `char *jsc_value_to_string(JSCValue *)` (caller frees with g_free).
@[typedef]
pub struct C.JSCValue {
}

// g_signal_connect_data connects a signal handler and returns its
// handler id (0 on failure in practice for a bad signal name).
// Header evidence: glib-2.0/gobject/gsignal.h declares
// `gulong g_signal_connect_data(gpointer, const gchar *, GCallback,
// gpointer, GClosureNotify, GConnectFlags)`, and the
// `g_signal_connect` macro expands to it with nil destroy_data and
// flags 0. WebKitUserContentManager.h documents connecting
// `"script-message-received::foobar"` with `G_CALLBACK(...)` before
// registering the handler name. The GIR WebKit2-4.1 entry for
// `script-message-received` (detailed, since 2.8) shows one
// `JavascriptResult` parameter, so the V callback takes
// (manager, js_result, user_data).
fn C.g_signal_connect_data(instance voidptr, detailed_signal &char, c_handler voidptr, data voidptr, destroy_data voidptr, connect_flags int) u64

// webkit_javascript_result_get_js_value returns the JSCValue borrowed
// from `js_result`; the result owns it.
// Header evidence: WebKitJavascriptResult.h declares
// `JSCValue *webkit_javascript_result_get_js_value(WebKitJavascriptResult *)`.
fn C.webkit_javascript_result_get_js_value(js_result voidptr) voidptr

// jsc_value_is_string reports whether `value` is a JS string.
// Header evidence: jsc/JSCValue.h declares
// `gboolean jsc_value_is_string(JSCValue *)`.
fn C.jsc_value_is_string(value voidptr) bool

// jsc_value_to_string converts `value` to a newly allocated UTF-8
// string. The caller owns it and must release it with `g_free`.
// Header evidence: jsc/JSCValue.h declares
// `char *jsc_value_to_string(JSCValue *)`.
fn C.jsc_value_to_string(value voidptr) &char

// g_free releases memory allocated by GLib/JavaScriptCore, such as
// the string returned by `jsc_value_to_string`.
// Header evidence: glib-2.0/glib/gmem.h declares `void g_free(gpointer)`.
fn C.g_free(mem voidptr)

// gtk_main_level reports the nesting level of the GTK main loop.
fn C.gtk_main_level() u32

fn C.vulpi_gtk_menu_layout(window voidptr, view voidptr)

fn C.vulpi_gtk_menu_set(window voidptr, view voidptr, entries voidptr, count int) int

fn C.vulpi_gtk_menu_popup(window voidptr, view voidptr, entries voidptr, count int) int
