// Windows WebView2 shim header for vulpi.webview.
//
// Plain-C ABI included by webview_windows.c.v into V's generated
// translation unit on Windows only. All COM, WRL-style refcounting,
// Win32 and WebView2 code lives in webview_windows_shim.cpp.
#ifndef VULPI_WEBVIEW_WINDOWS_SHIM_H
#define VULPI_WEBVIEW_WINDOWS_SHIM_H

#include "menu_native.h"

#ifdef __cplusplus
extern "C" {
#endif

// VulpiWv2MessageCallback receives one owning UTF-8 bridge message and source URL.
typedef void (*VulpiWv2MessageCallback)(void *ctx, const char *text, const char *source_url);

// VulpiWv2SchemeCallback handles a custom `vulpi://` request synchronously.
typedef void (*VulpiWv2SchemeCallback)(void *ctx, void *req_ctx, const char *uri);

// VulpiWv2NavCallback returns 1 to allow navigation/popup, 0 to cancel.
typedef int (*VulpiWv2NavCallback)(void *ctx, const char *url, int is_popup);

// VulpiWv2EvalCallback receives the eval_result outcome.
typedef void (*VulpiWv2EvalCallback)(unsigned long long eval_id, const char *result, const char *err_msg);

// VulpiWv2DispatchFn runs a queued callback on the Win32 main thread.
typedef void (*VulpiWv2DispatchFn)(void *data);

// vulpi_wv2_init_dispatcher initializes the main-thread message-only window.
void vulpi_wv2_init_dispatcher(void);

// vulpi_wv2_scheme_reply completes a WebResourceRequested callback synchronously.
void vulpi_wv2_scheme_reply(void *req_ctx, int status, const char *reason,
    const char *mime_type, const char *csp, const void *body, int body_len);

// vulpi_wv2_create builds the Win32 window and WebView2 controller.
void *vulpi_wv2_create(const char *title, int width, int height,
    const char *adapter_and_bridge_script, const char *user_data_folder,
    const char *app_id, int debug, int visible, int exit_on_last,
    int max_payload_bytes, VulpiWv2MessageCallback callback,
    VulpiWv2SchemeCallback scheme_cb, VulpiWv2NavCallback nav_cb,
    void *ctx, int timeout_ms, long *out_hresult);

// vulpi_wv2_destroy closes the controller/window and quits only on the last window.
void vulpi_wv2_destroy(void *handle);

// vulpi_wv2_navigate loads `url` (UTF-8, copied synchronously).
void vulpi_wv2_navigate(void *handle, const char *url);

// vulpi_wv2_load_html loads UTF-8 HTML via NavigateToString.
void vulpi_wv2_load_html(void *handle, const char *html);

// vulpi_wv2_eval evaluates `script` (UTF-8) fire-and-forget via ExecuteScript.
void vulpi_wv2_eval(void *handle, const char *script);

// vulpi_wv2_eval_result evaluates `script` and invokes `cb` with result/error.
void vulpi_wv2_eval_result(void *handle, const char *script,
    VulpiWv2EvalCallback cb, unsigned long long eval_id);

// vulpi_wv2_set_title sets the Win32 window title (UTF-8, copied).
void vulpi_wv2_set_title(void *handle, const char *title);

// vulpi_wv2_show shows the Win32 window and WebView2 controller.
void vulpi_wv2_show(void *handle);

// vulpi_wv2_hide hides the Win32 window and WebView2 controller.
void vulpi_wv2_hide(void *handle);

// vulpi_wv2_focus focuses the Win32 window.
void vulpi_wv2_focus(void *handle);

// vulpi_wv2_is_closed reports the handle closed flag (1/0).
int vulpi_wv2_is_closed(void *handle);

// vulpi_wv2_run runs the Win32 message loop until WM_QUIT/close.
void vulpi_wv2_run(void *handle);

// Install a window menu bar or clear it when count is zero.
int vulpi_wv2_menu_set(void *handle, const VulpiMenuEntry *entries, int count);

// Queue a native popup at the pointer; it is tracked by the message loop.
int vulpi_wv2_menu_popup(void *handle, const VulpiMenuEntry *entries, int count);

// vulpi_wv2_run_tray runs with a notification icon; 0 means setup failure.
int vulpi_wv2_run_tray(void *handle, const char *icon_name, const char *tooltip);

// vulpi_wv2_dispatch_main posts `fn(data)` to the main-thread message loop.
void vulpi_wv2_dispatch_main(VulpiWv2DispatchFn fn, void *data);

int vulpi_wv2_bounds_get(void *handle, int *x, int *y, int *w, int *h, int *position);
int vulpi_wv2_bounds_set(void *handle, int x, int y, int w, int h, int position);

#ifdef __cplusplus
}
#endif

#endif
