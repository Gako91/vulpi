// Windows WebView2 shim for vulpi.webview (C++).
//
// The only C++ file in the repo (ADR 0007). All COM/WebView2/Win32
// code lives here; V sees only the flat extern "C" vulpi_wv2_* ABI in
// webview_windows_shim.h. COM callback objects are hand-refcounted
// (no WRL dependency, so mingw gcc works).
#include "webview_windows_shim.h"

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <cwchar>

#include <atomic>
#include <cstdint>
#include <string>
#include <vector>
#include <utility>

#include "WebView2.h"

namespace {

constexpr UINT WM_VULPI_DISPATCH = WM_APP + 101;
const wchar_t kWindowClass[] = L"VulpiWebView2Window";
const wchar_t kDispatchClass[] = L"VulpiWebView2DispatchWindow";

std::atomic<int> g_wv2_open_windows{0};
std::atomic<HWND> g_dispatch_hwnd{nullptr};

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

std::wstring sanitize_app_id(const char *app_id) {
    std::string raw = (app_id != nullptr && app_id[0] != '\0') ? app_id : "vulpi";
    std::string clean;
    for (char ch : raw) {
        if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
            (ch >= '0' && ch <= '9') || ch == '.' || ch == '-' || ch == '_') {
            clean.push_back(ch);
        } else {
            clean.push_back('_');
        }
    }
    if (clean.empty()) clean = "vulpi";
    return utf8_to_utf16(clean.c_str());
}

std::wstring resolve_user_data_folder(const char *user_data_folder, const char *app_id) {
    if (user_data_folder != nullptr && user_data_folder[0] != '\0') {
        return utf8_to_utf16(user_data_folder);
    }
    wchar_t local_app_data[MAX_PATH] = {};
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", local_app_data, MAX_PATH);
    if (n > 0 && n < MAX_PATH) {
        return std::wstring(local_app_data) + L"\\" + sanitize_app_id(app_id) + L"\\WebView2";
    }
    return std::wstring();
}

struct VulpiWv2Handle {
    HWND hwnd = nullptr;
    ICoreWebView2Environment *env = nullptr;
    ICoreWebView2Controller *controller = nullptr;
    ICoreWebView2 *webview = nullptr;
    VulpiWv2MessageCallback callback = nullptr;
    VulpiWv2SchemeCallback scheme_cb = nullptr;
    VulpiWv2NavCallback nav_cb = nullptr;
    void *ctx = nullptr;
    std::wstring bridge_script;
    std::vector<std::string> menu_scripts;
    HMENU pending_popup = nullptr;
    std::vector<std::string> popup_scripts;
    int debug_flag = 0;
    int visible_flag = 1;
    int exit_on_last = 1;
    int max_payload_bytes = 1024 * 1024;
    bool closed = false;
    bool counted_closed = false;
    bool create_done = false;
    HRESULT create_hr = S_OK;
    NOTIFYICONDATAW tray{};
    bool tray_active = false;
    bool tray_mode = false;
    UINT taskbar_created = 0;
    UINT_PTR tray_timer = 0;
};

struct VulpiWv2SchemeRequestCtx {
    ICoreWebView2Environment *env = nullptr;
    ICoreWebView2WebResourceRequestedEventArgs *args = nullptr;
};

void vulpi_wv2_maybe_quit(VulpiWv2Handle *handle) {
    if (handle == nullptr || handle->counted_closed) return;
    handle->counted_closed = true;
    int prev = g_wv2_open_windows.fetch_sub(1);
    int remaining = prev - 1;
    if (remaining <= 0) {
        g_wv2_open_windows.store(0);
        if (handle->exit_on_last != 0) {
            PostQuitMessage(0);
        }
    }
}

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

constexpr UINT kTrayMessage = WM_APP + 31;
constexpr UINT_PTR kTrayTimer = 0x5654;

void tray_show(VulpiWv2Handle *handle) {
    if (!handle || !handle->hwnd || handle->closed) return;
    ShowWindow(handle->hwnd, SW_RESTORE);
    SetForegroundWindow(handle->hwnd);
}

void tray_remove(VulpiWv2Handle *handle) {
    if (!handle) return;
    if (handle->tray_active) Shell_NotifyIconW(NIM_DELETE, &handle->tray);
    handle->tray_active = false;
    if (handle->tray_timer && handle->hwnd)
        KillTimer(handle->hwnd, handle->tray_timer);
    handle->tray_timer = 0;
    handle->tray_mode = false;
}

bool tray_add(VulpiWv2Handle *handle) {
    handle->tray_active = Shell_NotifyIconW(NIM_ADD, &handle->tray) != FALSE;
    if (handle->tray_active) {
        handle->tray.uVersion = NOTIFYICON_VERSION_4;
        // If version negotiation fails, keep legacy mouse notifications.
        if (!Shell_NotifyIconW(NIM_SETVERSION, &handle->tray))
            handle->tray.uVersion = 0;
    }
    return handle->tray_active;
}

void tray_menu(VulpiWv2Handle *handle) {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;
    AppendMenuW(menu, MF_STRING, 1, L"Show");
    AppendMenuW(menu, MF_STRING, 2, L"Quit");
    POINT pt{};
    GetCursorPos(&pt);
    // A notification icon's menu must be foreground-owned and followed by WM_NULL.
    SetForegroundWindow(handle->hwnd);
    UINT command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY |
        TPM_RIGHTBUTTON, pt.x, pt.y, 0, handle->hwnd, nullptr);
    DestroyMenu(menu);
    PostMessageW(handle->hwnd, WM_NULL, 0, 0);
    if (command == 1) tray_show(handle);
    if (command == 2) {
        handle->closed = true;
        PostQuitMessage(0);
    }
}

LRESULT CALLBACK vulpi_dispatch_wnd_proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
    if (msg == WM_VULPI_DISPATCH) {
        auto fn = reinterpret_cast<VulpiWv2DispatchFn>(wparam);
        void *data = reinterpret_cast<void *>(lparam);
        if (fn != nullptr) {
            fn(data);
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

LRESULT CALLBACK vulpi_wnd_proc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
    VulpiWv2Handle *handle = handle_from_hwnd(hwnd);
    if (handle && handle->tray_mode && handle->taskbar_created &&
        msg == handle->taskbar_created) {
        // Explorer restarted; the shell has discarded the old icon.
        handle->tray_active = false;
        if (!tray_add(handle)) tray_show(handle);
        return 0;
    }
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
        case kTrayMessage:
            if (handle && handle->tray_active) {
                const UINT event = LOWORD(lparam);
                if (event == WM_LBUTTONUP || event == NIN_SELECT ||
                    event == NIN_KEYSELECT) tray_show(handle);
                if (event == WM_RBUTTONUP || event == WM_CONTEXTMENU)
                    tray_menu(handle);
            }
            return 0;
        case WM_TIMER:
            if (handle && handle->tray_mode && wparam == handle->tray_timer) {
                // Recover if Explorer disappears before TaskbarCreated arrives.
                if (!FindWindowW(L"Shell_TrayWnd", nullptr)) {
                    handle->tray_active = false;
                    if (!IsWindowVisible(hwnd)) tray_show(handle);
                } else if (!handle->tray_active) {
                    if (!tray_add(handle) && !IsWindowVisible(hwnd)) tray_show(handle);
                }
                return 0;
            }
            break;
        case WM_SIZE:
            update_bounds(handle);
            return 0;
        case WM_CLOSE:
            if (handle && handle->tray_active &&
                FindWindowW(L"Shell_TrayWnd", nullptr)) {
                ShowWindow(hwnd, SW_HIDE);
                return 0;
            }
            if (handle != nullptr) handle->closed = true;
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            if (handle != nullptr) {
                tray_remove(handle);
                clear_pending_popup(handle);
                handle->menu_scripts.clear();
                handle->closed = true;
                handle->hwnd = nullptr;
                vulpi_wv2_maybe_quit(handle);
            }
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
        LPWSTR src_wide = nullptr;
        std::string source_utf8;
        if (SUCCEEDED(args->get_Source(&src_wide)) && src_wide != nullptr) {
            source_utf8 = utf16_to_utf8(src_wide);
            CoTaskMemFree(src_wide);
        }
        LPWSTR wide = nullptr;
        if (FAILED(args->TryGetWebMessageAsString(&wide)) || wide == nullptr) return S_OK;
        std::string utf8 = utf16_to_utf8(wide);
        CoTaskMemFree(wide);
        if (owner->max_payload_bytes > 0 &&
            utf8.size() > static_cast<size_t>(owner->max_payload_bytes)) {
            return S_OK;
        }
        if (!utf8.empty()) {
            owner->callback(owner->ctx, utf8.c_str(), source_utf8.c_str());
        }
        return S_OK;
    }
};

struct WebResourceHandler final : ICoreWebView2WebResourceRequestedEventHandler {
    std::atomic<long> ref{1};
    VulpiWv2Handle *owner = nullptr;
    explicit WebResourceHandler(VulpiWv2Handle *o) : owner(o) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (ppv == nullptr) return E_POINTER;
        if (IsEqualGUID(riid, IID_IUnknown) || IsEqualGUID(riid, IID_ICoreWebView2WebResourceRequestedEventHandler)) {
            *ppv = static_cast<ICoreWebView2WebResourceRequestedEventHandler *>(this);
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
    HRESULT STDMETHODCALLTYPE Invoke(ICoreWebView2 *sender, ICoreWebView2WebResourceRequestedEventArgs *args) override {
        (void)sender;
        if (owner == nullptr || owner->scheme_cb == nullptr || owner->env == nullptr || args == nullptr) {
            return S_OK;
        }
        ICoreWebView2WebResourceRequest *req = nullptr;
        if (FAILED(args->get_Request(&req)) || req == nullptr) return S_OK;
        LPWSTR uri_wide = nullptr;
        std::string uri_utf8;
        if (SUCCEEDED(req->get_Uri(&uri_wide)) && uri_wide != nullptr) {
            uri_utf8 = utf16_to_utf8(uri_wide);
            CoTaskMemFree(uri_wide);
        }
        req->Release();
        if (uri_utf8.empty()) return S_OK;
        VulpiWv2SchemeRequestCtx req_ctx{owner->env, args};
        owner->scheme_cb(owner->ctx, &req_ctx, uri_utf8.c_str());
        return S_OK;
    }
};

struct NavigationStartingHandler final : ICoreWebView2NavigationStartingEventHandler {
    std::atomic<long> ref{1};
    VulpiWv2Handle *owner = nullptr;
    explicit NavigationStartingHandler(VulpiWv2Handle *o) : owner(o) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (ppv == nullptr) return E_POINTER;
        if (IsEqualGUID(riid, IID_IUnknown) || IsEqualGUID(riid, IID_ICoreWebView2NavigationStartingEventHandler)) {
            *ppv = static_cast<ICoreWebView2NavigationStartingEventHandler *>(this);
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
    HRESULT STDMETHODCALLTYPE Invoke(ICoreWebView2 *sender, ICoreWebView2NavigationStartingEventArgs *args) override {
        (void)sender;
        if (owner == nullptr || owner->nav_cb == nullptr || args == nullptr) return S_OK;
        LPWSTR uri_wide = nullptr;
        std::string uri_utf8;
        if (SUCCEEDED(args->get_Uri(&uri_wide)) && uri_wide != nullptr) {
            uri_utf8 = utf16_to_utf8(uri_wide);
            CoTaskMemFree(uri_wide);
        }
        if (owner->nav_cb(owner->ctx, uri_utf8.c_str(), 0) == 0) {
            args->put_Cancel(TRUE);
        }
        return S_OK;
    }
};

struct NewWindowHandler final : ICoreWebView2NewWindowRequestedEventHandler {
    std::atomic<long> ref{1};
    VulpiWv2Handle *owner = nullptr;
    explicit NewWindowHandler(VulpiWv2Handle *o) : owner(o) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (ppv == nullptr) return E_POINTER;
        if (IsEqualGUID(riid, IID_IUnknown) || IsEqualGUID(riid, IID_ICoreWebView2NewWindowRequestedEventHandler)) {
            *ppv = static_cast<ICoreWebView2NewWindowRequestedEventHandler *>(this);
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
    HRESULT STDMETHODCALLTYPE Invoke(ICoreWebView2 *sender, ICoreWebView2NewWindowRequestedEventArgs *args) override {
        (void)sender;
        if (args == nullptr) return S_OK;
        LPWSTR uri_wide = nullptr;
        std::string uri_utf8;
        if (SUCCEEDED(args->get_Uri(&uri_wide)) && uri_wide != nullptr) {
            uri_utf8 = utf16_to_utf8(uri_wide);
            CoTaskMemFree(uri_wide);
        }
        int allowed = (owner != nullptr && owner->nav_cb != nullptr)
            ? owner->nav_cb(owner->ctx, uri_utf8.c_str(), 1)
            : 0;
        args->put_Handled(TRUE);
        if (allowed != 0 && owner != nullptr && owner->webview != nullptr && !uri_utf8.empty()) {
            owner->webview->Navigate(utf8_to_utf16(uri_utf8.c_str()).c_str());
        }
        return S_OK;
    }
};

struct ExecuteScriptHandler final : ICoreWebView2ExecuteScriptCompletedHandler {
    std::atomic<long> ref{1};
    VulpiWv2EvalCallback cb = nullptr;
    unsigned long long eval_id = 0;
    ExecuteScriptHandler(VulpiWv2EvalCallback c, unsigned long long id) : cb(c), eval_id(id) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (ppv == nullptr) return E_POINTER;
        if (IsEqualGUID(riid, IID_IUnknown) || IsEqualGUID(riid, IID_ICoreWebView2ExecuteScriptCompletedHandler)) {
            *ppv = static_cast<ICoreWebView2ExecuteScriptCompletedHandler *>(this);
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
    HRESULT STDMETHODCALLTYPE Invoke(HRESULT errorCode, LPCWSTR resultObjectAsJson) override {
        if (cb == nullptr) return S_OK;
        if (FAILED(errorCode)) {
            cb(eval_id, "", "webview: ExecuteScript failed");
            return S_OK;
        }
        std::string utf8 = resultObjectAsJson != nullptr ? utf16_to_utf8(resultObjectAsJson) : std::string();
        cb(eval_id, utf8.c_str(), "");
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
        if (h->scheme_cb != nullptr) {
            webview->AddWebResourceRequestedFilter(L"vulpi://*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
            auto *res_handler = new WebResourceHandler(h);
            EventRegistrationToken res_token{};
            webview->add_WebResourceRequested(res_handler, &res_token);
            res_handler->Release();
        }
        if (h->nav_cb != nullptr) {
            auto *nav_handler = new NavigationStartingHandler(h);
            EventRegistrationToken nav_token{};
            webview->add_NavigationStarting(nav_handler, &nav_token);
            nav_handler->Release();

            auto *win_handler = new NewWindowHandler(h);
            EventRegistrationToken win_token{};
            webview->add_NewWindowRequested(win_handler, &win_token);
            win_handler->Release();
        }
        if (!h->bridge_script.empty()) {
            hr = webview->AddScriptToExecuteOnDocumentCreated(h->bridge_script.c_str(), nullptr);
            if (FAILED(hr)) {
                h->create_hr = hr;
                h->create_done = true;
                return S_OK;
            }
        }
        controller->put_IsVisible(h->visible_flag ? TRUE : FALSE);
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
        env->AddRef();
        h->env = env;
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

extern "C" void vulpi_wv2_init_dispatcher(void) {
    if (g_dispatch_hwnd.load() != nullptr) return;
    HINSTANCE instance = GetModuleHandleW(nullptr);
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = vulpi_dispatch_wnd_proc;
    wc.hInstance = instance;
    wc.lpszClassName = kDispatchClass;
    RegisterClassExW(&wc);
    HWND msg_hwnd = CreateWindowExW(0, kDispatchClass, L"", 0, 0, 0, 0, 0,
        HWND_MESSAGE, nullptr, instance, nullptr);
    if (msg_hwnd != nullptr) {
        HWND expected = nullptr;
        if (!g_dispatch_hwnd.compare_exchange_strong(expected, msg_hwnd)) {
            DestroyWindow(msg_hwnd);
        }
    }
}

extern "C" void vulpi_wv2_scheme_reply(void *req_ctx_ptr, int status, const char *reason,
    const char *mime_type, const char *csp, const void *body, int body_len) {
    auto *req_ctx = static_cast<VulpiWv2SchemeRequestCtx *>(req_ctx_ptr);
    if (req_ctx == nullptr || req_ctx->env == nullptr || req_ctx->args == nullptr) return;
    const BYTE *bytes = static_cast<const BYTE *>(body);
    UINT byte_len = (bytes != nullptr && body_len > 0) ? static_cast<UINT>(body_len) : 0;
    IStream *stream = SHCreateMemStream(bytes, byte_len);
    std::string headers_utf8 = "Content-Type: ";
    headers_utf8 += (mime_type != nullptr && mime_type[0] != '\0') ? mime_type : "application/octet-stream";
    headers_utf8 += "\r\nX-Content-Type-Options: nosniff\r\nCache-Control: no-cache";
    if (csp != nullptr && csp[0] != '\0') {
        headers_utf8 += "\r\nContent-Security-Policy: ";
        headers_utf8 += csp;
    }
    std::wstring w_reason = utf8_to_utf16(reason != nullptr ? reason : "OK");
    std::wstring w_headers = utf8_to_utf16(headers_utf8.c_str());
    ICoreWebView2WebResourceResponse *resp = nullptr;
    if (SUCCEEDED(req_ctx->env->CreateWebResourceResponse(
            stream, status, w_reason.c_str(), w_headers.c_str(), &resp)) && resp != nullptr) {
        req_ctx->args->put_Response(resp);
        resp->Release();
    }
    if (stream != nullptr) stream->Release();
}

extern "C" void *vulpi_wv2_create(const char *title, int width, int height,
    const char *adapter_and_bridge_script, const char *user_data_folder,
    const char *app_id, int debug, int visible, int exit_on_last,
    int max_payload_bytes, VulpiWv2MessageCallback callback,
    VulpiWv2SchemeCallback scheme_cb, VulpiWv2NavCallback nav_cb,
    void *ctx, int timeout_ms, long *out_hresult) {
    if (out_hresult != nullptr) *out_hresult = S_OK;
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(hr);
        return nullptr;
    }
    vulpi_wv2_init_dispatcher();
    HINSTANCE instance = GetModuleHandleW(nullptr);
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = vulpi_wnd_proc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kWindowClass;
    RegisterClassExW(&wc);

    auto *handle = new VulpiWv2Handle();
    handle->callback = callback;
    handle->scheme_cb = scheme_cb;
    handle->nav_cb = nav_cb;
    handle->ctx = ctx;
    handle->debug_flag = debug;
    handle->visible_flag = visible;
    handle->exit_on_last = exit_on_last;
    handle->max_payload_bytes = max_payload_bytes > 0 ? max_payload_bytes : (1024 * 1024);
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
    ShowWindow(hwnd, visible ? SW_SHOW : SW_HIDE);
    if (visible) UpdateWindow(hwnd);
    g_wv2_open_windows.fetch_add(1);

    HRESULT load_hr = S_OK;
    CreateEnvFn create_env = load_create_env(&load_hr);
    if (create_env == nullptr) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(load_hr);
        vulpi_wv2_destroy(handle);
        return nullptr;
    }
    std::wstring udf = resolve_user_data_folder(user_data_folder, app_id);
    PCWSTR udf_ptr = udf.empty() ? nullptr : udf.c_str();
    auto *env_handler = new EnvironmentHandler(handle, hwnd);
    hr = create_env(nullptr, udf_ptr, nullptr, env_handler);
    env_handler->Release();
    if (FAILED(hr)) {
        if (out_hresult != nullptr) *out_hresult = static_cast<long>(hr);
        vulpi_wv2_destroy(handle);
        return nullptr;
    }

    const ULONGLONG deadline = GetTickCount64() + static_cast<ULONGLONG>(timeout_ms > 0 ? timeout_ms : 10000);
    while (!handle->create_done) {
        if (GetTickCount64() >= deadline) {
            if (out_hresult != nullptr) *out_hresult = static_cast<long>(E_ABORT);
            vulpi_wv2_destroy(handle);
            return nullptr;
        }
        MSG msg{};
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
                if (out_hresult != nullptr) *out_hresult = static_cast<long>(E_ABORT);
                vulpi_wv2_destroy(handle);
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
    tray_remove(handle);
    // Disable the bridge before releasing anything it can reach.
    handle->callback = nullptr;
    handle->scheme_cb = nullptr;
    handle->nav_cb = nullptr;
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
    if (handle->env != nullptr) {
        handle->env->Release();
        handle->env = nullptr;
    }
    if (handle->hwnd != nullptr) {
        SetWindowLongPtrW(handle->hwnd, GWLP_USERDATA, 0);
        DestroyWindow(handle->hwnd);
        handle->hwnd = nullptr;
    }
    vulpi_wv2_maybe_quit(handle);
    delete handle;
}

extern "C" void vulpi_wv2_navigate(void *handle_ptr, const char *url) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->webview == nullptr || url == nullptr) return;
    handle->webview->Navigate(utf8_to_utf16(url).c_str());
}

extern "C" void vulpi_wv2_load_html(void *handle_ptr, const char *html) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->webview == nullptr || html == nullptr) return;
    handle->webview->NavigateToString(utf8_to_utf16(html).c_str());
}

extern "C" void vulpi_wv2_eval(void *handle_ptr, const char *script) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->webview == nullptr || script == nullptr) return;
    handle->webview->ExecuteScript(utf8_to_utf16(script).c_str(), nullptr);
}

extern "C" void vulpi_wv2_eval_result(void *handle_ptr, const char *script,
    VulpiWv2EvalCallback cb, unsigned long long eval_id) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->webview == nullptr || script == nullptr || cb == nullptr) return;
    auto *handler = new ExecuteScriptHandler(cb, eval_id);
    HRESULT hr = handle->webview->ExecuteScript(utf8_to_utf16(script).c_str(), handler);
    handler->Release();
    if (FAILED(hr)) {
        cb(eval_id, "", "webview: ExecuteScript failed");
    }
}

extern "C" void vulpi_wv2_set_title(void *handle_ptr, const char *title) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->hwnd == nullptr || title == nullptr) return;
    SetWindowTextW(handle->hwnd, utf8_to_utf16(title).c_str());
}

extern "C" void vulpi_wv2_show(void *handle_ptr) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->hwnd == nullptr) return;
    ShowWindow(handle->hwnd, SW_SHOW);
    UpdateWindow(handle->hwnd);
    if (handle->controller != nullptr) handle->controller->put_IsVisible(TRUE);
}

extern "C" void vulpi_wv2_hide(void *handle_ptr) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->hwnd == nullptr) return;
    ShowWindow(handle->hwnd, SW_HIDE);
    if (handle->controller != nullptr) handle->controller->put_IsVisible(FALSE);
}

extern "C" void vulpi_wv2_focus(void *handle_ptr) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (handle == nullptr || handle->hwnd == nullptr) return;
    ShowWindow(handle->hwnd, SW_SHOW);
    SetForegroundWindow(handle->hwnd);
    SetFocus(handle->hwnd);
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
        if (handle->closed && g_wv2_open_windows.load() <= 0) break;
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

extern "C" void vulpi_wv2_dispatch_main(VulpiWv2DispatchFn fn, void *data) {
    if (fn == nullptr) return;
    HWND target = g_dispatch_hwnd.load();
    if (target == nullptr) {
        vulpi_wv2_init_dispatcher();
        target = g_dispatch_hwnd.load();
    }
    if (target != nullptr) {
        PostMessageW(target, WM_VULPI_DISPATCH, reinterpret_cast<WPARAM>(fn),
            reinterpret_cast<LPARAM>(data));
    }
}

extern "C" int vulpi_wv2_bounds_get(void *ptr, int *x, int *y, int *w, int *h, int *position) {
    auto *handle = static_cast<VulpiWv2Handle *>(ptr);
    if (!handle || handle->closed || !IsWindow(handle->hwnd) ||
        IsIconic(handle->hwnd) || IsZoomed(handle->hwnd)) return 0;
    RECT frame{};
    if (!GetWindowRect(handle->hwnd, &frame)) return 0;
    *x = frame.left; *y = frame.top;
    *w = frame.right - frame.left; *h = frame.bottom - frame.top; *position = 1;
    return 1;
}
extern "C" int vulpi_wv2_bounds_set(void *ptr, int x, int y, int w, int h, int position) {
    auto *handle = static_cast<VulpiWv2Handle *>(ptr);
    if (!handle || handle->closed || !IsWindow(handle->hwnd) ||
        IsIconic(handle->hwnd) || IsZoomed(handle->hwnd)) return 0;
    RECT desired{x, y, x + w, y + h};
    if (!position && !GetWindowRect(handle->hwnd, &desired)) return 0;
    HMONITOR monitor = MonitorFromRect(&desired, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info{}; info.cbSize = sizeof(info);
    if (!monitor || !GetMonitorInfoW(monitor, &info)) return 0;
    const RECT &area = info.rcWork;
    if (w > area.right - area.left) w = area.right - area.left;
    if (h > area.bottom - area.top) h = area.bottom - area.top;
    x = desired.left; y = desired.top;
    if (x < area.left) x = area.left;
    if (y < area.top) y = area.top;
    if (x + w > area.right) x = area.right - w;
    if (y + h > area.bottom) y = area.bottom - h;
    return SetWindowPos(handle->hwnd, nullptr, x, y, w, h,
        SWP_NOZORDER | SWP_NOACTIVATE) ? 1 : 0;
}
extern "C" int vulpi_wv2_run_tray(void *handle_ptr, const char *icon_name,
                                  const char *tooltip) {
    auto *handle = static_cast<VulpiWv2Handle *>(handle_ptr);
    if (!handle || handle->closed || !handle->hwnd || handle->tray_mode)
        return 0;
    const std::wstring name = utf8_to_utf16(icon_name);
    LPCWSTR resource = nullptr;
    if (name == L"application-x-executable") resource = IDI_APPLICATION;
    else if (name == L"dialog-information") resource = IDI_INFORMATION;
    else if (name == L"dialog-warning") resource = IDI_WARNING;
    else if (name == L"dialog-error") resource = IDI_ERROR;
    if (!resource) return 0;
    HICON icon = LoadIconW(nullptr, resource); // shared system icon; do not destroy
    if (!icon) return 0;
    handle->tray = {};
    handle->tray.cbSize = sizeof(handle->tray);
    handle->tray.hWnd = handle->hwnd;
    handle->tray.uID = 1;
    handle->tray.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    handle->tray.uCallbackMessage = kTrayMessage;
    handle->tray.hIcon = icon;
    const std::wstring tip = utf8_to_utf16(tooltip);
    if (tip.empty()) return 0;
    const size_t capacity = sizeof(handle->tray.szTip) / sizeof(wchar_t);
    size_t length = tip.size() < capacity - 1 ? tip.size() : capacity - 1;
    // Avoid leaving an unmatched UTF-16 high surrogate on truncation.
    if (length && tip[length - 1] >= 0xd800 && tip[length - 1] <= 0xdbff) --length;
    std::wmemcpy(handle->tray.szTip, tip.data(), length);
    handle->tray.szTip[length] = L'\0';
    handle->taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
    if (!tray_add(handle)) return 0;
    handle->tray_mode = true;
    handle->tray_timer = SetTimer(handle->hwnd, kTrayTimer, 1000, nullptr);
    if (!handle->tray_timer) {
        tray_remove(handle);
        return 0;
    }
    vulpi_wv2_run(handle);
    tray_remove(handle);
    return 1;
}
