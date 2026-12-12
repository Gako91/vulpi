// Current-user, current-application startup preference. No arbitrary
// commands, elevation, silent startup changes, or background retry.
#ifndef VULPI_AUTOSTART_NATIVE_H
#define VULPI_AUTOSTART_NATIVE_H
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#include <windows.h>
#include <wchar.h>
static int vulpi_autostart(const char *app, int operation) {
    wchar_t exe[32768], name[128], expected[32770];
    DWORD n = GetModuleFileNameW(NULL, exe, 32768);
    if (!n || n >= 32768 || wcschr(exe, L'"')) return -1;
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, app, -1, name, 128)) return -1;
    expected[0] = L'"';
    for (DWORD i = 0; i < n; ++i) expected[i + 1] = exe[i];
    expected[n + 1] = L'"'; expected[n + 2] = 0;
    HKEY key = NULL;
    const wchar_t *subkey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
    LONG rc = RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0,
        KEY_QUERY_VALUE | (operation < 0 ? 0 : KEY_SET_VALUE), &key);
    if (rc == ERROR_FILE_NOT_FOUND && operation != 1) return 0;
    if (rc == ERROR_FILE_NOT_FOUND && operation == 1)
        rc = RegCreateKeyExW(HKEY_CURRENT_USER, subkey, 0, NULL, 0,
            KEY_QUERY_VALUE | KEY_SET_VALUE, NULL, &key, NULL);
    if (rc != ERROR_SUCCESS) return -1;
    wchar_t actual[32770] = {0};
    DWORD bytes = sizeof(actual), type = 0;
    rc = RegQueryValueExW(key, name, NULL, &type, (BYTE *)actual, &bytes);
    int present = rc == ERROR_SUCCESS;
    int result = -1;
    if (rc != ERROR_SUCCESS && rc != ERROR_FILE_NOT_FOUND) goto done;
    if (present && (type != REG_SZ || bytes != (n + 3) * sizeof(wchar_t) ||
        memcmp(actual, expected, bytes) != 0)) goto done;
    if (operation < 0) result = present;
    else if (operation == 0) {
        result = !present || RegDeleteValueW(key, name) == ERROR_SUCCESS ? 0 : -1;
    } else {
        result = RegSetValueExW(key, name, 0, REG_SZ, (const BYTE *)expected,
            (n + 3) * sizeof(wchar_t)) == ERROR_SUCCESS ? 1 : -1;
    }
done:
    RegCloseKey(key);
    return result;
}
#elif defined(__APPLE__)
#import <Cocoa/Cocoa.h>
#import <ServiceManagement/ServiceManagement.h>
static int vulpi_autostart(const char *app, int operation) {
    if (![NSThread isMainThread]) return -1;
    @autoreleasepool {
        NSString *identifier = [NSString stringWithUTF8String:app];
        NSBundle *bundle = [NSBundle mainBundle];
        if (![bundle.bundleIdentifier isEqualToString:identifier] ||
            ![bundle.bundlePath.pathExtension isEqualToString:@"app"]) return -1;
        if (@available(macOS 13.0, *)) {
            SMAppService *service = [SMAppService mainAppService];
            if (!service) return -1;
            if (operation == 1 && service.status == SMAppServiceStatusNotRegistered) {
                NSError *error = nil;
                if (![service registerAndReturnError:&error] &&
                    service.status != SMAppServiceStatusRequiresApproval) return -1;
            } else if (operation == 0 && service.status != SMAppServiceStatusNotRegistered) {
                NSError *error = nil;
                if (![service unregisterAndReturnError:&error]) return -1;
            }
            switch (service.status) {
                case SMAppServiceStatusEnabled: return 1;
                case SMAppServiceStatusNotRegistered: return 0;
                case SMAppServiceStatusRequiresApproval: return 2;
                default: return -1;
            }
        }
        return -1;
    }
}
#elif defined(__linux__)
#include <gio/gio.h>
#include <glib/gstdio.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

static int vulpi_autostart(const char *app, int operation) {
    char *exe = g_file_read_link("/proc/self/exe", NULL);
    if (!exe || !g_utf8_validate(exe, -1, NULL) || !g_path_is_absolute(exe)) {
        g_free(exe); return -1;
    }
    // Reject desktop entry control characters and field codes instead
    // of accepting an executable path whose meaning could change.
    if (strpbrk(exe, "\n\r\t%\\\"\x60$") || !g_file_test(exe, G_FILE_TEST_IS_REGULAR)) {
        g_free(exe); return -1;
    }
    char *entry = g_strdup_printf("[Desktop Entry]\nType=Application\nName=%s\nExec=\"%s\"\n", app, exe);
    g_free(exe);
    if (strnlen(entry, 65536) == 65536) { g_free(entry); return -1; }
    char *dir = g_build_filename(g_get_user_config_dir(), "autostart", NULL);
    char *name = g_strconcat(app, ".desktop", NULL);
    char *path = g_build_filename(dir, name, NULL);
    g_free(name);
    int result = -1;
    struct stat st;
    int present = lstat(path, &st) == 0;
    if (!present && errno != ENOENT) goto done;
    if (present) {
        if (!S_ISREG(st.st_mode) || st.st_uid != getuid() || st.st_size > 65536) goto done;
        int fd = open(path, O_RDONLY | O_NOFOLLOW);
        if (fd < 0) goto done;
        struct stat actual;
        char content[65537];
        ssize_t n = read(fd, content, sizeof(content));
        int same = fstat(fd, &actual) == 0 && actual.st_dev == st.st_dev &&
            actual.st_ino == st.st_ino && n == (ssize_t)strnlen(entry, 65536) &&
            memcmp(content, entry, (size_t)n) == 0;
        close(fd);
        if (!same) goto done;
    }
    if (operation < 0) result = present;
    else if (operation == 0) result = !present || g_unlink(path) == 0 ? 0 : -1;
    else if (present) result = 1;
    else {
        if (g_mkdir_with_parents(dir, 0700) != 0) goto done;
        int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
        if (fd < 0) goto done;
        size_t len = strnlen(entry, 65536);
        size_t off = 0;
        while (off < len) {
            ssize_t n = write(fd, entry + off, len - off);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) break;
            off += (size_t)n;
        }
        int ok = off == len && fsync(fd) == 0;
        if (close(fd) != 0) ok = 0;
        if (!ok) g_unlink(path);
        result = ok ? 1 : -1;
    }
done:
    g_free(entry); g_free(path); g_free(dir);
    return result;
}
#endif
#endif
