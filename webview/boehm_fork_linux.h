/* Guard Boehm GC at-fork handling on Linux builds that link V's prebuilt
 * thirdparty/tcc/lib/libgc.a (or older libgc) where fork_child_proc() does
 * not guard against NULL when WebKitGTK, GLib, GStreamer, or libdbus calls
 * fork() from an internal C/C++ worker thread unknown to the collector.
 */
#ifndef VULPI_BOEHM_FORK_LINUX_H
#define VULPI_BOEHM_FORK_LINUX_H

#if defined(__linux__) && (defined(_VGCBOEHM) || defined(CUSTOM_DEFINE_gcboehm))
extern void GC_set_handle_fork(int value);

#if defined(__GNUC__) || defined(__clang__) || defined(__TINYC__)
__attribute__((constructor))
#endif
static void vulpi_disable_boehm_atfork_linux(void) {
    GC_set_handle_fork(0);
}
#endif

#endif
