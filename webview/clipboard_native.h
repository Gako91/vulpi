// Native clipboard ABI. Returned strings belong to the caller.
#ifndef VULPI_CLIPBOARD_NATIVE_H
#define VULPI_CLIPBOARD_NATIVE_H
#include <stdlib.h>
#include <string.h>

static char *vulpi_clipboard_copy(const char *text, int limit, int *status) {
    if (!text || limit < 0) return NULL;
    size_t max_len = (size_t)limit;
    size_t len = strnlen(text, max_len + 1);
    if (len > max_len) return NULL;
    char *out = (char *)calloc(len + 1, 1);
    if (out) {
        for (size_t i = 0; i <= len; ++i) out[i] = text[i];
        *status = 1;
    }
    return out;
}
static void vulpi_clipboard_free(char *text) { free(text); }

#if defined(_WIN32)
#include <windows.h>
#include <wchar.h>
static char *vulpi_clipboard_read(int limit, int *status) {
    *status = -1;
    if (!OpenClipboard(NULL)) return NULL;
    char *out = NULL;
    if (!IsClipboardFormatAvailable(CF_UNICODETEXT)) {
        *status = 0;
        CloseClipboard();
        return NULL;
    }
    HANDLE data = GetClipboardData(CF_UNICODETEXT);
    if (data) {
        SIZE_T bytes = GlobalSize(data);
        const wchar_t *wide = (const wchar_t *)GlobalLock(data);
        if (wide) {
            size_t units = bytes / sizeof(wchar_t);
            if (units > (size_t)limit + 1) units = (size_t)limit + 1;
            if (wmemchr(wide, L'\0', units)) {
                int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                    wide, -1, NULL, 0, NULL, NULL);
                if (n > 0 && n - 1 <= limit) {
                    out = (char *)calloc((size_t)n, 1);
                    if (out && !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                        wide, -1, out, n, NULL, NULL)) {
                        free(out); out = NULL;
                    }
                    if (out) *status = 1;
                }
            }
            GlobalUnlock(data);
        }
    }
    CloseClipboard();
    return out;
}
static int vulpi_clipboard_write(const char *text) {
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    if (n <= 0) return 0;
    HGLOBAL data = GlobalAlloc(GMEM_MOVEABLE, (SIZE_T)n * sizeof(wchar_t));
    if (!data) return 0;
    wchar_t *wide = (wchar_t *)GlobalLock(data);
    if (!wide) { GlobalFree(data); return 0; }
    int converted = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, wide, n);
    GlobalUnlock(data);
    if (!converted) { GlobalFree(data); return 0; }
    // EmptyClipboard requires a real owner HWND before SetClipboardData.
    HWND owner = CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 0, 0,
        HWND_MESSAGE, NULL, GetModuleHandleW(NULL), NULL);
    if (!owner) { GlobalFree(data); return 0; }
    int ok = 0;
    if (OpenClipboard(owner)) {
        if (EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, data)) {
            ok = 1;
            data = NULL; // ownership transferred to the operating system
        }
        CloseClipboard();
    }
    DestroyWindow(owner);
    if (data) GlobalFree(data);
    return ok;
}
#elif defined(__APPLE__)
#import <Cocoa/Cocoa.h>
static char *vulpi_clipboard_read(int limit, int *status) {
    *status = -1;
    if (![NSThread isMainThread] || CGMainDisplayID() == 0) return NULL;
    @autoreleasepool {
        NSPasteboard *board = [NSPasteboard generalPasteboard];
        if (!board) return NULL;
        NSString *text = [board stringForType:NSPasteboardTypeString];
        if (!text) { *status = 0; return NULL; }
        NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
        if (!bytes || bytes.length > (NSUInteger)limit) return NULL;
        if (bytes.length && memchr(bytes.bytes, 0, bytes.length)) return NULL;
        return vulpi_clipboard_copy(text.UTF8String, limit, status);
    }
}
static int vulpi_clipboard_write(const char *text) {
    if (![NSThread isMainThread] || CGMainDisplayID() == 0) return 0;
    @autoreleasepool {
        NSString *value = [NSString stringWithUTF8String:text];
        NSPasteboard *board = [NSPasteboard generalPasteboard];
        if (!value || !board) return 0;
        [board clearContents];
        return [board setString:value forType:NSPasteboardTypeString] ? 1 : 0;
    }
}
#elif defined(__linux__)
#include <gtk/gtk.h>
static char *vulpi_clipboard_read(int limit, int *status) {
    *status = -1;
    if (!gtk_init_check(NULL, NULL)) return NULL;
    GtkClipboard *board = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    if (!board) return NULL;
    if (!gtk_clipboard_wait_is_text_available(board)) {
        *status = 0;
        return NULL;
    }
    char *text = gtk_clipboard_wait_for_text(board);
    char *out = NULL;
    if (text && g_utf8_validate(text, -1, NULL))
        out = vulpi_clipboard_copy(text, limit, status);
    g_free(text);
    return out;
}
static int vulpi_clipboard_write(const char *text) {
    if (!g_utf8_validate(text, -1, NULL) || !gtk_init_check(NULL, NULL)) return 0;
    GtkClipboard *board = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    if (!board) return 0;
    gtk_clipboard_set_text(board, text, -1);
    gtk_clipboard_set_can_store(board, NULL, 0);
    // Clipboard manager persistence is best-effort on Linux.
    gtk_clipboard_store(board);
    return 1;
}
#endif
#endif
