// Nonblocking native lock; the OS releases it on process exit.
#ifndef VULPI_SINGLE_INSTANCE_NATIVE_H
#define VULPI_SINGLE_INSTANCE_NATIVE_H
#include <stdlib.h>

#if defined(_WIN32)
#include <windows.h>
#include <wchar.h>
static void *vulpi_instance_claim(const char *app, int *status) {
    *status = -1;
    wchar_t name[160] = L"Local\\Vulpi.Instance.";
    size_t prefix = wcsnlen(name, 160);
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, app, -1,
        name + prefix, (int)(160 - prefix))) return NULL;
    // Presence of the kernel object (not recursive thread ownership)
    // constitutes the guard. The handle keeps it alive.
    HANDLE mutex = CreateMutexW(NULL, FALSE, name);
    DWORD err = GetLastError();
    if (!mutex) return NULL;
    if (err == ERROR_ALREADY_EXISTS) {
        CloseHandle(mutex);
        *status = 0;
        return NULL;
    }
    *status = 1;
    return mutex;
}
static void vulpi_instance_close(void *handle) { if (handle) CloseHandle(handle); }
#elif defined(__linux__) || defined(__APPLE__)
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <errno.h>

static void *vulpi_instance_claim(const char *app, int *status) {
    *status = -1;
    uid_t uid = getuid();
    char directory[128];
    int n = snprintf(directory, sizeof(directory), "/tmp/vulpi-instances-%lu",
        (unsigned long)uid);
    if (n <= 0 || n >= (int)sizeof(directory)) return NULL;
    if (mkdir(directory, 0700) != 0 && errno != EEXIST) return NULL;
    int dir = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dir < 0) return NULL;
    struct stat st;
    if (fstat(dir, &st) != 0 || !S_ISDIR(st.st_mode) ||
        st.st_uid != uid || (st.st_mode & 077) != 0) {
        close(dir); return NULL;
    }
    int fd = openat(dir, app, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    close(dir);
    if (fd < 0) return NULL;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != uid ||
        st.st_nlink != 1 || (st.st_mode & 077) != 0) {
        close(fd); return NULL;
    }
    int rc;
    do { rc = flock(fd, LOCK_EX | LOCK_NB); } while (rc != 0 && errno == EINTR);
    if (rc != 0) {
        if (errno == EWOULDBLOCK || errno == EAGAIN) *status = 0;
        close(fd); return NULL;
    }
    int *guard = (int *)calloc(1, sizeof(int));
    if (!guard) { close(fd); return NULL; }
    *guard = fd;
    *status = 1;
    return guard;
}
static void vulpi_instance_close(void *handle) {
    int *guard = (int *)handle;
    if (!guard) return;
    close(*guard);
    free(guard);
    // Never unlink a lock file: another process could hold its inode.
}
#endif
#endif
