// Windows WebView2 shim header for vulpi.webview.
//
// Plain-C ABI included by webview_windows.c.v into V's generated
// translation unit on Windows only. All COM, WRL-style refcounting,
// Win32 and WebView2 code lives in webview_windows_shim.cpp, which is
// precompiled to webview_windows_shim.o in CI (ADR 0007 step 0
// verdict: prebuilt C++ object + `-cc gcc` + `-lstdc++`). Strings
// passed from V are UTF-8, NUL-terminated, copied synchronously by
// the shim, and never retained. Message text handed to the V
// callback is an owning UTF-8 copy owned by the shim; the shim frees
// it immediately after the callback returns, so V must clone it
// before freeing (see on_windows_script_message in
// webview_windows.v). This header is MIT (Vulpi); the WebView2 SDK
// headers it is used with remain under Microsoft's license and are
// never vendored into git (fetched in CI, pinned 1.0.4370.26).
#ifndef VULPI_WEBVIEW_WINDOWS_SHIM_H
#define VULPI_WEBVIEW_WINDOWS_SHIM_H

#include "menu_native.h"

#ifdef __cplusplus
extern "C" {
#endif

// VulpiWv2MessageCallback receives one owning UTF-8 bridge message.
typedef void (*VulpiWv2MessageCallback)(void *ctx, const char *text);

// vulpi_wv2_create builds the Win32 window, then synchronously creates
// the WebView2 environment and controller by running a nested message
// pump until the controller callback fires or `timeout_ms` elapses.
// `adapter_and_bridge_script` is injected at document start (the shim
// registers add_WebMessageReceived before returning). Returns an
// opaque handle or NULL on failure; on failure *out_hresult (when
// non-NULL) carries the failing HRESULT (or E_FAIL / E_TIMEOUT-style
// shim HRESULT) so V can return a typed BackendError carrying it.
// `callback` is `fn (ctx, text)`; `ctx` is passed back verbatim.
void *vulpi_wv2_create(const char *title, int width, int height,
    const char *adapter_and_bridge_script, int debug,
    VulpiWv2MessageCallback callback, void *ctx, int timeout_ms,
    long *out_hresult);

// vulpi_wv2_destroy closes the controller, destroys the window, wakes
// the run loop, and releases the handle. It is NULL-safe.
void vulpi_wv2_destroy(void *handle);

// vulpi_wv2_navigate loads `url` (UTF-8, copied synchronously).
void vulpi_wv2_navigate(void *handle, const char *url);

// vulpi_wv2_eval evaluates `script` (UTF-8) fire-and-forget via
// ICoreWebView2::ExecuteScript.
void vulpi_wv2_eval(void *handle, const char *script);

// vulpi_wv2_set_title sets the Win32 window title (UTF-8, copied).
void vulpi_wv2_set_title(void *handle, const char *title);

// vulpi_wv2_is_closed reports the handle closed flag (1/0).
int vulpi_wv2_is_closed(void *handle);

// vulpi_wv2_run runs the Win32 message loop until WM_QUIT/close.
void vulpi_wv2_run(void *handle);

// Install a window menu bar or clear it when count is zero.
int vulpi_wv2_menu_set(void *handle, const VulpiMenuEntry *entries, int count);

// Queue a native popup at the pointer; it is tracked by the message loop.
int vulpi_wv2_menu_popup(void *handle, const VulpiMenuEntry *entries, int count);

#ifdef __cplusplus
}
#endif

#endif
