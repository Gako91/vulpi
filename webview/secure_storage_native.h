// OS vault ABI; no plaintext fallback. Only namespaced generic entries.
#ifndef VULPI_SECURE_STORAGE_NATIVE_H
#define VULPI_SECURE_STORAGE_NATIVE_H
#include <stdlib.h>
#include <string.h>

static void vulpi_credential_wipe(void *data, size_t n) {
    volatile unsigned char *p = (volatile unsigned char *)data;
    while (n--) *p++ = 0;
}
static void vulpi_credential_free(char *value) {
    if (value) { vulpi_credential_wipe(value, strnlen(value, 2049)); free(value); }
}
static char *vulpi_credential_copy(const void *value, size_t n) {
    if (n > 2048 || (n && (!value || memchr(value, 0, n)))) return NULL;
    char *out = (char *)calloc(n + 1, 1);
    if (out) { for (size_t i = 0; i < n; ++i) out[i] = ((const char *)value)[i]; out[n] = 0; }
    return out;
}

#if defined(_WIN32)
#include <windows.h>
#include <wincred.h>
#include <stdio.h>
static int vulpi_credential_target(const char *app, const char *key, wchar_t target[280]) {
    char name[280];
    int n = snprintf(name, sizeof(name), "Vulpi:%s:%s", app, key);
    return n > 0 && n < (int)sizeof(name) &&
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, name, -1, target, 280);
}
static int vulpi_credential_set(const char *app, const char *key, const char *value) {
    wchar_t target[280];
    if (!vulpi_credential_target(app, key, target)) return 0;
    if (*value && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value, -1, NULL, 0))
        return 0;
    CREDENTIALW cred = {0};
    cred.Type = CRED_TYPE_GENERIC;
    cred.TargetName = target;
    cred.CredentialBlob = (LPBYTE)value;
    cred.CredentialBlobSize = (DWORD)strnlen(value, 2049);
    cred.Persist = CRED_PERSIST_LOCAL_MACHINE;
    cred.UserName = L"Vulpi";
    return CredWriteW(&cred, 0) != 0;
}
static char *vulpi_credential_get(const char *app, const char *key, int *status) {
    *status = -1;
    wchar_t target[280];
    if (!vulpi_credential_target(app, key, target)) return NULL;
    PCREDENTIALW cred = NULL;
    if (!CredReadW(target, CRED_TYPE_GENERIC, 0, &cred)) {
        if (GetLastError() == ERROR_NOT_FOUND) *status = 0;
        return NULL;
    }
    char *out = vulpi_credential_copy(cred->CredentialBlob, cred->CredentialBlobSize);
    if (cred->CredentialBlob) vulpi_credential_wipe(cred->CredentialBlob, cred->CredentialBlobSize);
    CredFree(cred);
    if (out && *out && !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, out, -1, NULL, 0)) {
        vulpi_credential_free(out); out = NULL;
    }
    if (out) *status = 1;
    return out;
}
static int vulpi_credential_delete(const char *app, const char *key) {
    wchar_t target[280];
    if (!vulpi_credential_target(app, key, target)) return 0;
    if (CredDeleteW(target, CRED_TYPE_GENERIC, 0)) return 1;
    return GetLastError() == ERROR_NOT_FOUND;
}
#elif defined(__APPLE__)
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
static CFMutableDictionaryRef vulpi_credential_query(const char *app, const char *key) {
    CFStringRef service = CFStringCreateWithCString(NULL, app, kCFStringEncodingUTF8);
    CFStringRef account = CFStringCreateWithCString(NULL, key, kCFStringEncodingUTF8);
    CFMutableDictionaryRef query = CFDictionaryCreateMutable(NULL, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (query && service && account) {
        CFDictionarySetValue(query, kSecClass, kSecClassGenericPassword);
        CFDictionarySetValue(query, kSecAttrService, service);
        CFDictionarySetValue(query, kSecAttrAccount, account);
    } else if (query) { CFRelease(query); query = NULL; }
    if (service) CFRelease(service);
    if (account) CFRelease(account);
    return query;
}
static int vulpi_credential_set(const char *app, const char *key, const char *value) {
    CFStringRef utf8 = CFStringCreateWithCString(NULL, value, kCFStringEncodingUTF8);
    if (!utf8) return 0;
    CFRelease(utf8);
    CFMutableDictionaryRef query = vulpi_credential_query(app, key);
    if (!query) return 0;
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)value, (CFIndex)strnlen(value, 2049));
    if (!data) { CFRelease(query); return 0; }
    const void *keys[] = {kSecValueData};
    const void *values[] = {data};
    CFDictionaryRef update = CFDictionaryCreate(NULL, keys, values, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    OSStatus status = update ? SecItemUpdate(query, update) : errSecAllocate;
    if (status == errSecItemNotFound) {
        CFDictionarySetValue(query, kSecValueData, data);
        status = SecItemAdd(query, NULL);
    }
    if (update) CFRelease(update);
    CFRelease(data); CFRelease(query);
    return status == errSecSuccess;
}
static char *vulpi_credential_get(const char *app, const char *key, int *status) {
    *status = -1;
    CFMutableDictionaryRef query = vulpi_credential_query(app, key);
    if (!query) return NULL;
    CFDictionarySetValue(query, kSecReturnData, kCFBooleanTrue);
    CFDictionarySetValue(query, kSecMatchLimit, kSecMatchLimitOne);
    CFTypeRef result = NULL;
    OSStatus rc = SecItemCopyMatching(query, &result);
    CFRelease(query);
    char *out = NULL;
    if (rc == errSecItemNotFound) *status = 0;
    if (rc == errSecSuccess && result && CFGetTypeID(result) == CFDataGetTypeID()) {
        CFDataRef data = (CFDataRef)result;
        out = vulpi_credential_copy(CFDataGetBytePtr(data), (size_t)CFDataGetLength(data));
        if (out) {
            CFStringRef valid = CFStringCreateWithCString(NULL, out, kCFStringEncodingUTF8);
            if (!valid) { vulpi_credential_free(out); out = NULL; }
            else { CFRelease(valid); *status = 1; }
        }
    }
    if (result) CFRelease(result);
    return out;
}
static int vulpi_credential_delete(const char *app, const char *key) {
    CFMutableDictionaryRef query = vulpi_credential_query(app, key);
    if (!query) return 0;
    OSStatus rc = SecItemDelete(query);
    CFRelease(query);
    return rc == errSecSuccess || rc == errSecItemNotFound;
}
#elif defined(__linux__)
#include <gio/gio.h>
#include <dlfcn.h>
// Dynamically resolve the stable libsecret ABI, so headless builds do
// not require libsecret development headers. Missing service fails closed.
typedef struct {
    void *lib;
    void *schema;
    void *(*schema_new)(const char *, int, ...);
    void (*schema_unref)(void *);
    gboolean (*store)(const void *, const char *, const char *, const char *, GCancellable *, GError **, ...);
    char *(*lookup)(const void *, GCancellable *, GError **, ...);
    gboolean (*clear)(const void *, GCancellable *, GError **, ...);
    void (*password_free)(char *);
} VulpiSecretApi;
static int vulpi_secret_load(VulpiSecretApi *api) {
    api->lib = dlopen("libsecret-1.so.0", RTLD_NOW | RTLD_LOCAL | RTLD_NODELETE);
    if (!api->lib) return 0;
    *(void **)(&api->schema_new) = dlsym(api->lib, "secret_schema_new");
    *(void **)(&api->schema_unref) = dlsym(api->lib, "secret_schema_unref");
    *(void **)(&api->store) = dlsym(api->lib, "secret_password_store_sync");
    *(void **)(&api->lookup) = dlsym(api->lib, "secret_password_lookup_sync");
    *(void **)(&api->clear) = dlsym(api->lib, "secret_password_clear_sync");
    *(void **)(&api->password_free) = dlsym(api->lib, "secret_password_free");
    if (!api->schema_new || !api->schema_unref || !api->store || !api->lookup ||
        !api->clear || !api->password_free) { dlclose(api->lib); return 0; }
    api->schema = api->schema_new("org.vulpi.Credential", 0,
        "application", 0, "account", 0, NULL);
    if (!api->schema) { dlclose(api->lib); return 0; }
    return 1;
}
static void vulpi_secret_close(VulpiSecretApi *api) {
    api->schema_unref(api->schema);
    // RTLD_NODELETE keeps registered GObject class code loaded.
    dlclose(api->lib);
}
static int vulpi_credential_set(const char *app, const char *key, const char *value) {
    if (!g_utf8_validate(value, -1, NULL)) return 0;
    VulpiSecretApi api = {0};
    if (!vulpi_secret_load(&api)) return 0;
    GError *err = NULL;
    char *label = g_strdup_printf("Vulpi: %s / %s", app, key);
    gboolean ok = api.store(api.schema, "default", label, value, NULL, &err,
        "application", app, "account", key, NULL);
    g_free(label);
    if (err) { g_error_free(err); ok = FALSE; }
    vulpi_secret_close(&api);
    return ok;
}
static char *vulpi_credential_get(const char *app, const char *key, int *status) {
    *status = -1;
    VulpiSecretApi api = {0};
    if (!vulpi_secret_load(&api)) return NULL;
    GError *err = NULL;
    char *secret = api.lookup(api.schema, NULL, &err, "application", app, "account", key, NULL);
    char *out = NULL;
    if (!err) {
        if (!secret) *status = 0;
        else if (g_utf8_validate(secret, -1, NULL)) {
            out = vulpi_credential_copy(secret, strnlen(secret, 2049));
            if (out) *status = 1;
        }
    }
    if (secret) api.password_free(secret);
    if (err) g_error_free(err);
    vulpi_secret_close(&api);
    return out;
}
static int vulpi_credential_delete(const char *app, const char *key) {
    VulpiSecretApi api = {0};
    if (!vulpi_secret_load(&api)) return 0;
    GError *err = NULL;
    api.clear(api.schema, NULL, &err, "application", app, "account", key, NULL);
    int ok = err == NULL;
    if (err) g_error_free(err);
    vulpi_secret_close(&api);
    return ok;
}
#endif
#endif
