// Windows C FFI declarations for vulpi.webview (WebView2).
//
// This file is the only Windows place that declares C symbols. The
// real C++/COM implementation lives in webview_windows_shim.cpp and
// is precompiled to webview_windows_shim.o by CI before any V build
// (ADR 0007 step 0 verdict: prebuilt C++ object + `-cc gcc`, never
// tcc). The WebView2 SDK is pinned Microsoft.Web.WebView2
// 1.0.4370.26, fetched in CI (SHA-256 recorded in ci.yml) under
// thirdparty/webview2/1.0.4370.26/ with Microsoft's LICENSE.txt kept
// beside it; no SDK file is vendored into git. See webview.v for the
// documented FFI boundary.
module webview

$if windows {
	#flag windows @VMODROOT/webview_windows_shim.o
	#flag windows -lstdc++
	// No WebView2LoaderStatic.lib: it is MSVC-ABI only and cannot link
	// under mingw. The shim loads WebView2Loader.dll dynamically;
	// applications must ship that DLL beside the executable.
	#flag windows -lole32 -loleaut32 -luuid -luser32 -lgdi32 -lshell32 -lversion -lshlwapi -ladvapi32
	#include "@VMODROOT/webview_windows_shim.h"

	// vulpi_wv2_create builds the Win32 window and synchronously
	// creates the WebView2 controller via a nested message pump with
	// timeout_ms. It returns an opaque handle or nil; on failure
	// out_hresult carries the failing HRESULT.
	fn C.vulpi_wv2_create(title &char, width int, height int, adapter_and_bridge_script &char, debug int, callback voidptr, ctx voidptr, timeout_ms int, out_hresult &int) voidptr

	// vulpi_wv2_destroy closes the controller/window and releases the handle. Nil-safe.
	fn C.vulpi_wv2_destroy(handle voidptr)

	// vulpi_wv2_navigate loads `url` (UTF-8, copied synchronously).
	fn C.vulpi_wv2_navigate(handle voidptr, url &char)

	// vulpi_wv2_eval evaluates `script` (UTF-8) fire-and-forget via ExecuteScript.
	fn C.vulpi_wv2_eval(handle voidptr, script &char)

	// vulpi_wv2_set_title sets the window title (UTF-8, copied).
	fn C.vulpi_wv2_set_title(handle voidptr, title &char)

	// vulpi_wv2_is_closed reports the handle closed flag (1/0).
	fn C.vulpi_wv2_is_closed(handle voidptr) int

	// vulpi_wv2_run runs the Win32 message loop until close.
	fn C.vulpi_wv2_run(handle voidptr)

	// vulpi_wv2_run_tray runs the native tray loop; 0 means setup failed.
	fn C.vulpi_wv2_run_tray(handle voidptr, icon_name &char, tooltip &char) int
}
