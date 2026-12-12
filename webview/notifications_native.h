// Native notification ABI. A successful call owns a submission ticket;
// no backend guarantees presentation (OS permissions and settings apply).
#ifndef VULPI_NOTIFICATIONS_NATIVE_H
#define VULPI_NOTIFICATIONS_NATIVE_H
#include <stdlib.h>

#if defined(_WIN32)
#include <windows.h>
#include <shellapi.h>
#define VULPI_NOTIFICATION_MESSAGE (WM_APP + 42)
typedef struct {
    HWND window;
    NOTIFYICONDATAW icon;
} VulpiNotificationTicket;

static void vulpi_notification_remove(VulpiNotificationTicket *ticket) {
    HWND window = ticket->window;
    if (!window) return;
    ticket->window = NULL;
    KillTimer(window, 1);
    Shell_NotifyIconW(NIM_DELETE, &ticket->icon);
    SetWindowLongPtrW(window, GWLP_USERDATA, 0);
    DestroyWindow(window);
}
static LRESULT CALLBACK vulpi_notification_wndproc(HWND window, UINT msg,
    WPARAM wparam, LPARAM lparam) {
    VulpiNotificationTicket *ticket =
        (VulpiNotificationTicket *)GetWindowLongPtrW(window, GWLP_USERDATA);
    if (ticket && ((msg == WM_TIMER && wparam == 1) ||
        (msg == VULPI_NOTIFICATION_MESSAGE && (lparam == NIN_BALLOONHIDE ||
        lparam == NIN_BALLOONTIMEOUT || lparam == NIN_BALLOONUSERCLICK)))) {
        vulpi_notification_remove(ticket);
        return 0;
    }
    return DefWindowProcW(window, msg, wparam, lparam);
}
static void *vulpi_notification_show(const char *title, const char *body) {
    VulpiNotificationTicket *ticket =
        (VulpiNotificationTicket *)calloc(1, sizeof(*ticket));
    if (!ticket) return NULL;
    NOTIFYICONDATAW *icon = &ticket->icon;
    // Fail rather than truncate text at the shell's UTF-16 field limits.
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, title, -1,
        icon->szInfoTitle, (int)(sizeof(icon->szInfoTitle) / sizeof(wchar_t))) ||
        !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, body, -1,
        icon->szInfo, (int)(sizeof(icon->szInfo) / sizeof(wchar_t)))) {
        free(ticket); return NULL;
    }
    HINSTANCE instance = GetModuleHandleW(NULL);
    WNDCLASSW wc = {0};
    wc.lpfnWndProc = vulpi_notification_wndproc;
    wc.hInstance = instance;
    wc.lpszClassName = L"VulpiNotificationWindow";
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        free(ticket); return NULL;
    }
    HWND window = CreateWindowExW(0, wc.lpszClassName, L"", 0,
        0, 0, 0, 0, NULL, NULL, instance, NULL);
    if (!window) { free(ticket); return NULL; }
    ticket->window = window;
    SetWindowLongPtrW(window, GWLP_USERDATA, (LONG_PTR)ticket);
    icon->cbSize = sizeof(*icon);
    icon->hWnd = window;
    icon->uID = 1;
    icon->uFlags = NIF_ICON | NIF_MESSAGE;
    icon->uCallbackMessage = VULPI_NOTIFICATION_MESSAGE;
    icon->hIcon = LoadIconW(NULL, MAKEINTRESOURCEW(32512));
    if (!icon->hIcon || !Shell_NotifyIconW(NIM_ADD, icon)) {
        vulpi_notification_remove(ticket); free(ticket); return NULL;
    }
    icon->uFlags = NIF_INFO;
    icon->dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
    if (!Shell_NotifyIconW(NIM_MODIFY, icon) || !SetTimer(window, 1, 30000, NULL)) {
        vulpi_notification_remove(ticket); free(ticket); return NULL;
    }
    return ticket;
}
static int vulpi_notification_state(void *handle) { (void)handle; return 1; }
static void vulpi_notification_close(void *handle) {
    VulpiNotificationTicket *ticket = (VulpiNotificationTicket *)handle;
    if (!ticket) return;
    vulpi_notification_remove(ticket);
    free(ticket);
}
#elif defined(__APPLE__)
#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>

// Copied completion blocks retain the ticket until asynchronous
// authorization/submission completes, even if the V owner closes it.
@interface VulpiNotificationJob : NSObject
@property(atomic, assign) int submissionState;
@end
@implementation VulpiNotificationJob
@end

static void *vulpi_notification_show(const char *title, const char *body) {
    if (![NSThread isMainThread] || CGMainDisplayID() == 0) return NULL;
    @autoreleasepool {
        NSBundle *bundle = [NSBundle mainBundle];
        // UNUserNotificationCenter needs a real application identity.
        if (!bundle.bundleIdentifier ||
            ![bundle.bundlePath.pathExtension isEqualToString:@"app"]) return NULL;
        NSString *heading = [NSString stringWithUTF8String:title];
        NSString *message = [NSString stringWithUTF8String:body];
        if (!heading || !message) return NULL;
        UNUserNotificationCenter *center = nil;
        @try {
            center = [UNUserNotificationCenter currentNotificationCenter];
        } @catch (NSException *exception) {
            (void)exception;
            return NULL;
        }
        if (!center) return NULL;
        VulpiNotificationJob *job = [[VulpiNotificationJob alloc] init];
        if (!job) return NULL;
        job.submissionState = 0;
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = heading;
        content.body = message;
        UNNotificationRequest *request = [UNNotificationRequest
            requestWithIdentifier:[[NSUUID UUID] UUIDString] content:content trigger:nil];
        [content release];
        if (!request) { [job release]; return NULL; }
        [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert
            completionHandler:^(BOOL granted, NSError *error) {
                if (!granted || error) { job.submissionState = -1; return; }
                [center addNotificationRequest:request withCompletionHandler:^(NSError *submitError) {
                    job.submissionState = submitError ? -1 : 1;
                }];
            }];
        return (void *)job;
    }
}
static int vulpi_notification_state(void *handle) {
    return ((VulpiNotificationJob *)handle).submissionState;
}
static void vulpi_notification_close(void *handle) {
    [(VulpiNotificationJob *)handle release];
}
#elif defined(__linux__)
#include <gio/gio.h>
static void *vulpi_notification_show(const char *title, const char *body) {
    if (!g_utf8_validate(title, -1, NULL) || !g_utf8_validate(body, -1, NULL)) return NULL;
    // Allocate the ticket before asking the desktop service to submit.
    int *ticket = (int *)malloc(sizeof(int));
    if (!ticket) return NULL;
    GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL);
    if (!bus) { free(ticket); return NULL; }
    char *escaped = g_markup_escape_text(body, -1);
    GVariant *reply = g_dbus_connection_call_sync(bus,
        "org.freedesktop.Notifications", "/org/freedesktop/Notifications",
        "org.freedesktop.Notifications", "Notify",
        g_variant_new("(susss@as@a{sv}i)", "Vulpi", (guint32)0, "", title, escaped,
            g_variant_new_strv(NULL, 0),
            g_variant_new_array(G_VARIANT_TYPE("{sv}"), NULL, 0), -1),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 5000, NULL, NULL);
    g_free(escaped);
    g_object_unref(bus);
    if (!reply) { free(ticket); return NULL; }
    g_variant_unref(reply);
    *ticket = 1;
    return ticket;
}
static int vulpi_notification_state(void *handle) { return *(int *)handle; }
static void vulpi_notification_close(void *handle) { free(handle); }
#endif
#endif
