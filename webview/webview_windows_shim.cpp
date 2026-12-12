// Windows WebView2 shim for vulpi.webview (C++).
//
// The only C++ file in the repo (ADR 0007). All COM/WebView2/Win32
// code lives here; V sees only the flat extern "C" vulpi_wv2_* ABI in
// webview_windows_shim.h. COM callback objects are hand-refcounted
// (no WRL dependency, so mingw gcc works). WebView2 creation is two
// chained async callbacks while Vulpi create() is synchronous, so
// vulpi_wv2_create runs a nested message pump with a timeout.
// Ownership: strings from V are UTF-8 and copied synchronously to
// UTF-16; message text to V is converted UTF-16 -> owning UTF-8
// (std::string buffer) and freed after the V callback returns, so
// the V callback clones before this function returns. The WebView2
// SDK (Microsoft.Web.WebView2 1.0.4370.26) is fetched in CI under
// thirdparty/webview2/ with its LICENSE.txt kept beside it; no SDK
// file is vendored into git or relicensed under MIT.
#include "webview_windows_shim.h"

// The shim uses the wide (W) Win32 APIs explicitly; define UNICODE so
// generic macros (e.g. IDC_ARROW) resolve to their wide forms too.
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <objbase.h>

#include <atomic>
#include <cstdint>
#include <string>
#include <vector>
#include <utility>

#include "WebView2.h"

namespace {

std::wstring utf8_to_utf16(const char *text) {
    if (text == nullptr) return std::wstring();
    int len = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
    if (len <= 1) return std::wstring();
    std::wstring out(static_cast<size_t>(len - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text, -1, &out[0], len);
    return out;
}

std::string utf16_to_utf8(const wchar_t *text) {
    if (text == nullptr) return std::string();
    int len = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
    if (len <= 1) return std::string();
    std::string out(static_cast<size_t>(len - 1), '\0');
    WideCharToMultiByte(CP_UTF8, 0, text, -1, &out[0], len, nullptr, nullptr);
    return out;
}

struct VulpiWv2Handle {
    HWND hwnd = nullptr;
    ICoreWebView2Controller *controller = nullptr;
    ICoreWebView2 *webview = nullptr;
    VulpiWv2MessageCallback callback = nullptr;
    void *ctx = nullptr;
    std::wstring bridge_script;
    std::vector<std::string> menu_scripts;
    HMENU pending_popup = nullptr;
    std::vector<std::string> popup_scripts;
    int debug_flag = 0;
    bool closed = false;
    bool create_done = false;
    HRESULT create_hr = S_OK;
};

VulpiWv2Handle *handle_from_hwnd(HWND hwnd) {
    return reinterpret_cast<VulpiWv2Handle *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
}

void update_bounds(VulpiWv2Handle *handle) {
    if (handle == nullptr || handle->controller == nullptr || handle->hwnd == nullptr) return;
    RECT rect{};
    if (GetClientRect(handle->hwnd, &rect)) {
        handle->controller->put_Bounds(rect);
    }
}

// Menu ids are one-based indices into the corresponding script array.
// All captions and scripts are copied before returning across the C ABI.
constexpr UINT kPopupMessage = WM_APP + 1;

std::wstring literal_menu_label(const char *label) {
    std::wstring wide = utf8_to_utf16(label);
    std::wstring escaped;
    for (wchar_t ch : wide) {
        if (ch == L'&') escaped += L'&';
        escaped += ch;
    }
    return escaped;
}

HMENU build_native_menu(const VulpiMenuEntry *entries, int count,
    bool application, std::vector<std::string> &scripts) {
    HMENU root = application ? CreateMenu() : CreatePopupMenu();
    if (root == nullptr) return nullptr;
    std::vector<HMENU> parents(static_cast<size_t>(count), nullptr);
    scripts.resize(static_cast<size_t>(count));
    for (int i = 0; i < count; ++i) {
        const VulpiMenuEntry &entry = entries[i];
        HMENU parent = entry.parent < 0 ? root : parents[entry.parent];
        UINT flags = entry.enabled ? MF_ENABLED : MF_GRAYED;
        BOOL ok = FALSE;
        if (entry.kind == 2) {
            ok = AppendMenuW(parent, MF_SEPARATOR, 0, nullptr);
        } else {
            std::wstring label = literal_menu_label(entry.label);
            if (entry.kind == 1) {
                HMENU child = CreatePopupMenu();
                if (child != nullptr) {
                    ok = AppendMenuW(parent, flags | MF_POPUP,
                        reinterpret_cast<UINT_PTR>(child), label.c_str());
                    if (ok) parents[i] = child;
                    else DestroyMenu(child);
                }
            } else {
                ok = AppendMenuW(parent, flags | MF_STRING,
                    static_cast<UINT_PTR>(i + 1), label.c_str());
                if (ok && entry.enabled) scripts[i] = entry.script;
            }
        }
        if (!ok) {
            DestroyMenu(root); // recursively destroys attached submenus
            return nullptr;
        }
    }
    return root;
}

void dispatch_menu_action(VulpiWv2Handle *handle,
    const std::vector<std::string> &scripts, UINT id) {
    if (handle == nullptr || handle->closed || id == 0 || id > scripts.size()) return;
    if (!scripts[id - 1].empty()) vulpi_wv2_eval(handle, scripts[id - 1].c_str());
}

void clear_pending_popup(VulpiWv2Handle *handle) {
    if (handle->pending_popup != nullptr) DestroyMenu(handle->pending_popup);
    handle->pending_popup = nullptr;
    handle->popup_scripts.clear();
}

LRESULT CALLBACK vulpi_wnd_proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
    VulpiWv2Handle *handle = handle_from_hwnd(hwnd);
    switch (msg) {
        case WM_COMMAND:
            if (handle != nullptr && HIWORD(wparam) == 0 && lparam == 0) {
                dispatch_menu_action(handle, handle->menu_scripts, LOWORD(wparam));
                return 0;
            }
            break;
        case kPopupMessage:
            if (handle != nullptr && !handle->closed && handle->pending_popup != nullptr) {
                HMENU menu = handle->pending_popup;
                handle->pending_popup = nullptr;
                auto scripts = std::move(handle->popup_scripts);
                POINT point{};
                UINT chosen = 0;
                if (GetCursorPos(&point)) {
                    chosen = TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_NONOTIFY |
                        TPM_RIGHTBUTTON, point.x, point.y, hwnd, nullptr);
                }
                DestroyMenu(menu);
                // Tracking pumps messages. Resolve the owner again in case
                // the window was closed while the popup was open.
                if (IsWindow(hwnd)) dispatch_menu_action(handle_from_hwnd(hwnd), scripts, chosen);
            }
            return 0;
        case WM_SIZE:
            update_bounds(handle);
            return 0;
        case WM_CLOSE:
            if (handle != nullptr) handle->closed = true;
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            if (handle != nullptr) {
                handle->closed = true;
                clear_pending_popup(handle);
                handle->menu_scripts.clear();
            }
            PostQuitMessage(0);
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

// --- COM event handlers (manual IUnknown refcounting, no WRL) ---

struct WebMessageHandler final : ICoreWebView2WebMessageReceivedEventHandler {
    std::atomic<long> ref{1};
    VulpiWv2Handle *owner = nullptr;
    explicit WebMessageHandler(VulpiWv2Handle *o) : owner(o) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (ppv == nullptr) return E_POINTER;
        if (IsEqualGUID(riid, IID_IUnknown) || IsEqualGUID(riid, IID_ICoreWebView2WebMessageReceivedEventHandler)) {
            *ppv = static_cast<ICoreWebView2WebMessageReceivedEventHandler *>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return static_cast<ULONG>(++ref); }
    ULONG STDMETHODCALLTYPE Release() override {
        long n = --ref;
        if (n == 0) delete this;
        return static_cast<ULONG>(n);
    }
    HRESULT STDMETHODCALLTYPE Invoke(ICoreWebView2 *sender, ICoreWebView2WebMessageReceivedEventArgs *args) override {
        (void)sender;
        if (owner == nullptr || owner->callback == nullptr || owner->ctx == nullptr || args == nullptr) return S_OK;
        LPWSTR wide = nullptr;
        // Non-string messages fail here and are dropped, mirroring the
        // Linux/Darwin string guards.
        if (FAILED(args->TryGetWebMessageAsString(&wide)) || wide == nullptr) return S_OK;
        std::string utf8 = utf16_to_utf8(wide);
        CoTaskMemFree(wide);
        if (!utf8.empty()) owner->callback(owner->ctx, utf8.c_str());
        return S_OK;
    }
};

struct ControllerHandler final : ICoreWebView2CreateCoreWebView2ControllerCompletedHandler {
    std::atomic<long> ref{1};
    VulpiWv2Handle *owner = nullptr;
    explicit ControllerHandler(VulpiWv2Handle *o) : owner(o) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (ppv == nullptr) return E_POINTER;
        if (IsEqualGUID(riid, IID_IUnknown) || IsEqualGUID(riid, IID_ICoreWebView2CreateCoreWebView2ControllerCompletedHandler)) {
            *ppv = static_cast<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return static_cast<ULONG>(++ref); }
    ULONG STDMETHODCALLTYPE Release() override {
        long n = --ref;
        if (n == 0) delete this;
        return static_cast<ULONG>(n);
    }
    HRESULT STDMETHODCALLTYPE Invoke(HRESULT hr, ICoreWebView2Controller *controller) override {
        VulpiWv2Handle *h = owner;
        if (h == nullptr) return S_OK;
        if (FAILED(hr) || controller == nullptr) {
            h->create_hr = FAILED(hr) ? hr : E_FAIL;
            h->create_done = true;
            return S_OK;
        }
        controller->AddRef();
        h->controller = controller;
        ICoreWebView2 *webview = nullptr;
        hr = controller->get_CoreWebView2(&webview);
        if (FAILED(hr) || webview == nullptr) {
            h->create_hr = FAILED(hr) ? hr : E_FAIL;
            h->create_done = true;
            return S_OK;
        }
        h->webview = webview;
        if (h->debug_flag) {
            ICoreWebView2Settings *settings = nullptr;
            if (SUCCEEDED(webview->get_Settings(&settings)) && settings != nullptr) {
                settings->put_AreDevToolsEnabled(TRUE);
                settings->Release();
            }
        }
        auto *msg_handler = new WebMessageHandler(h);
        EventRegistrationToken token{};
        hr = webview->add_WebMessageReceived(msg_handler, &token);
        msg_handler->Release();
        if (FAILED(hr)) {
            h->create_hr = hr;
            h->create_done = true;
            return S_OK;
        }
        if (!h->bridge_script.empty()) {
            // nullptr completion handler: fire-and-forget.
            hr = webview->AddScriptToExecuteOnDocumentCreated(h->bridge_script.c_str(), nullptr);
            if (FAILED(hr)) {
                h->create_hr = hr;
                h->create_done = true;
                return S_OK;
            }
        }
        controller->put_IsVisible(TRUE);
        update_bounds(h);
        h->create_hr = S_OK;
        h->create_done = true;
        return S_OK;
    }
};

struct EnvironmentHandler final : ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler {
    std::atomic<long> ref{1};
    VulpiWv2Handle *owner = nullptr;
    HWND hwnd = nullptr;
    EnvironmentHandler(VulpiWv2Handle *o, HWND w) : owner(o), hwnd(w) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (ppv == nullptr) return E_POINTER;
        if (IsEqualGUID(riid, IID_IUnknown) || IsEqualGUID(riid, IID_ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler)) {
            *ppv = static_cast<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return static_cast<ULONG>(++ref); }
    ULONG STDMETHODCALLTYPE Release() override {
        long n = --ref;
        if (n == 0) delete this;
        return static_cast<ULONG>(n);
    }
    HRESULT STDMETHODCALLTYPE Invoke(HRESULT hr, ICoreWebView2Environment *env) override {
        VulpiWv2Handle *h = owner;
        if (h == nullptr) return S_OK;
        if (FAILED(hr) || env == nullptr) {
            h->create_hr = FAILED(hr) ? hr : E_FAIL;
            h->create_done = true;
            return S_OK;
        }
        auto *ctrl_handler = new ControllerHandler(h);
        hr = env->CreateCoreWebView2Controller(hwnd, ctrl_handler);
        ctrl_handler->Release();
        if (FAILED(hr)) {
            h->create_hr = hr;
            h->create_done = true;
        }
        return S_OK;
    }
};

const wchar_t kWindowClass[] = L"VulpiWebView2Window";

// WebView2LoaderStatic.lib is built for the MSVC ABI and cannot link
// under mingw (MSVC-mangled STL symbols, duplicate IID definitions).
// Load CreateCoreWebView2EnvironmentWithOptions dynamically from
// WebView2Loader.dll instead: it searches beside the executable
// first, then the current directory, then the default DLL search
// path. Applications must ship WebView2Loader.dll beside the exe.
using CreateEnvFn = HRESULT(STDAPICALLTYPE *)(
    PCWSTR, PCWSTR, ICoreWebView2EnvironmentOptions *,
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *);

CreateEnvFn load_create_env(HRESULT *out_hr) {
    static CreateEnvFn fn = nullptr;
    static HRESULT cached_hr = S_OK;
    if (fn != nullptr || cached_hr != S_OK) {
        if (out_hr != nullptr) *out_hr = cached_hr;
        return fn;
    }
    HMODULE mod = nullptr;
    wchar_t exe_dir[MAX_PATH];
    DWORD n = GetModuleFileNameW(nullptr, exe_dir, MAX_PATH);
    if (n > 0 && n < MAX_PATH) {
        for (DWORD i = n; i > 0; --i) {
            if (exe_dir[i - 1] == L'\\' || exe_dir[i - 1] == L'/') {
                exe_dir[i - 1] = L'\0';
                break;
            }
        }
        std::wstring candidate = std::wstring(exe_dir) + L"\\WebView2Loader.dll";
        mod = LoadLibraryW(candidate.c_str());
    }
    if (mod == nullptr) mod = LoadLibraryW(L"WebView2Loader.dll");
    if (mod == nullptr) {
        cached_hr = HRESULT_FROM_WIN32(GetLastError());
        if (out_hr != nullptr) *out_hr = cached_hr;
        return nullptr;
    }
    fn = reinterpret_cast<CreateEnvFn>(
        GetProcAddress(mod, "CreateCoreWebView2EnvironmentWithOptions"));
    if (fn == nullptr) {
        cached_hr = HRESULT_FROM_WIN32(GetLastError());
        if (out_hr != nullptr) *out_hr = cached_hr;
        return nullptr;
    }
    cached_hr = S_OK;
    if (out_hr != nullptr) *out_hr = S_OK;
    return fn;
}

} // namespace

extern "C" void *vulpi_wv2_create(const char *title, int width, int height,
    const char *adapter_and_bridge_script, int debug,
    VulpiWv2MessageCallback callback, void *ctx, int timeout_ms, long *out_hresult) {
    if (out_hresult != nullptr) *out_hresult = S_OK;
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(hr);
        return nullptr;
    }
    HINSTANCE instance = GetModuleHandleW(nullptr);
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = vulpi_wnd_proc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kWindowClass;
    RegisterClassExW(&wc); // ERROR_CLASS_ALREADY_EXISTS is fine.

    auto *handle = new VulpiWv2Handle();
    handle->callback = callback;
    handle->ctx = ctx;
    handle->debug_flag = debug;
    handle->bridge_script = utf8_to_utf16(adapter_and_bridge_script);

    std::wstring wtitle = utf8_to_utf16(title != nullptr ? title : "Vulpi");
    HWND hwnd = CreateWindowExW(0, kWindowClass, wtitle.c_str(),
        WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT,
        width > 0 ? width : 1024, height > 0 ? height : 768,
        nullptr, nullptr, instance, nullptr);
    if (hwnd == nullptr) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(HRESULT_FROM_WIN32(GetLastError()));
        delete handle;
        return nullptr;
    }
    handle->hwnd = hwnd;
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(handle));
    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    HRESULT load_hr = S_OK;
    CreateEnvFn create_env = load_create_env(&load_hr);
    if (create_env == nullptr) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(load_hr);
        DestroyWindow(hwnd);
        delete handle;
        return nullptr;
    }
    auto *env_handler = new EnvironmentHandler(handle, hwnd);
    hr = create_env(nullptr, nullptr, nullptr, env_handler);
    env_handler->Release();
    if (FAILED(hr)) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(hr);
        DestroyWindow(hwnd);
        delete handle;
        return nullptr;
    }

    // Nested message pump: WebView2 completion callbacks are posted to
    // this thread, so pumping here makes async creation synchronous
    // for V without deadlocking. Timeout returns a typed failure.
    const ULONGLONG deadline = GetTickCount64() + static_cast<ULONGLONG>(timeout_ms > 0 ? timeout_ms : 10000);
    while (!handle->create_done) {
        if (GetTickCount64() >= deadline) {
            if (out_hresult != nullptr) *out_hresult = static_cast<long>(E_ABORT);
            DestroyWindow(hwnd);
            delete handle;
            return nullptr;
        }
        MSG msg{};
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
                if (out_hresult != nullptr) *out_hresult = static_cast<long>(E_ABORT);
                delete handle;
                return nullptr;
            }
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        MsgWaitForMultipleObjects(0, nullptr, FALSE, 10, QS_ALLINPUT);
    }
    if (FAILED(handle->create_hr) || handle->webview == nullptr) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(handle->create_hr);
        vulpi_wv2_destroy(handle);
        return nullptr;
    }
    return handle;
}

extern "C" void vulpi_wv2_destroy(void *handle_ptr) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr) return;
    handle->closed = true;
    clear_pending_popup(handle);
    // Disable the bridge before releasing anything it can reach.
    handle->callback = nullptr;
    handle->ctx = nullptr;
    if (handle->controller != nullptr) {
        handle->controller->Close();
        handle->controller->Release();
        handle->controller = nullptr;
    }
    if (handle->webview != nullptr) {
        handle->webview->Release();
        handle->webview = nullptr;
    }
    if (handle->hwnd != nullptr) {
        SetWindowLongPtrW(handle->hwnd, GWLP_USERDATA, 0);
        DestroyWindow(handle->hwnd);
        handle->hwnd = nullptr;
    }
    PostQuitMessage(0);
    delete handle;
}

extern "C" void vulpi_wv2_navigate(void *handle_ptr, const char *url) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->webview == nullptr || url == nullptr) return;
    handle->webview->Navigate(utf8_to_utf16(url).c_str());
}

extern "C" void vulpi_wv2_eval(void *handle_ptr, const char *script) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->webview == nullptr || script == nullptr) return;
    handle->webview->ExecuteScript(utf8_to_utf16(script).c_str(), nullptr);
}

extern "C" void vulpi_wv2_set_title(void *handle_ptr, const char *title) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->hwnd == nullptr || title == nullptr) return;
    SetWindowTextW(handle->hwnd, utf8_to_utf16(title).c_str());
}

extern "C" int vulpi_wv2_is_closed(void *handle_ptr) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr) return 1;
    return handle->closed ? 1 : 0;
}

extern "C" void vulpi_wv2_run(void *handle_ptr) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->closed) return;
    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
        if (handle->closed) break;
    }
}

extern "C" int vulpi_wv2_menu_set(void *handle_ptr,
    const VulpiMenuEntry *entries, int count) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->closed || !IsWindow(handle->hwnd)) return 0;
    std::vector<std::string> scripts;
    HMENU menu = count > 0 ? build_native_menu(entries, count, true, scripts) : nullptr;
    if (count > 0 && menu == nullptr) return 0;
    HMENU old = GetMenu(handle->hwnd);
    if (!SetMenu(handle->hwnd, menu)) {
        if (menu != nullptr) DestroyMenu(menu);
        return 0;
    }
    if (old != nullptr) DestroyMenu(old);
    handle->menu_scripts = std::move(scripts);
    DrawMenuBar(handle->hwnd);
    update_bounds(handle);
    return 1;
}

extern "C" int vulpi_wv2_menu_popup(void *handle_ptr,
    const VulpiMenuEntry *entries, int count) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->closed || !IsWindow(handle->hwnd) ||
        count <= 0 || handle->pending_popup != nullptr) return 0;
    std::vector<std::string> scripts;
    HMENU menu = build_native_menu(entries, count, false, scripts);
    if (menu == nullptr) return 0;
    handle->pending_popup = menu;
    handle->popup_scripts = std::move(scripts);
    // WebView2 disallows nested modal message loops from its callbacks.
    // Track only after returning to the Win32 message loop.
    if (!PostMessageW(handle->hwnd, kPopupMessage, 0, 0)) {
        clear_pending_popup(handle);
        return 0;
    }
    return 1;
}
