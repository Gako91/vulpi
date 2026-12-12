module webview

$if linux {
	#pkgconfig gio-2.0
	#include "@VMODROOT/global_shortcuts_native.h"
} $else $if darwin {
	#flag darwin -framework Cocoa -framework Carbon
	#include "@VMODROOT/global_shortcuts_native.h"
} $else $if windows {
	#flag windows -luser32
	#include "@VMODROOT/global_shortcuts_native.h"
}

$if linux || darwin || windows {
	fn C.vulpi_shortcut_register(key &char, mask int, id &char, description &char) voidptr
	fn C.vulpi_shortcut_state(handle voidptr) int
	fn C.vulpi_shortcut_take(handle voidptr) int
	fn C.vulpi_shortcut_close(handle voidptr)

	fn native_shortcut_register(opts ShortcutOptions) !GlobalShortcut {
		handle := C.vulpi_shortcut_register(opts.key.str, opts.modifier_mask(), opts.id.str,
			opts.description.str)
		if handle == unsafe { nil } {
			return BackendError{
				message: 'webview: global shortcut registration failed or unavailable'
			}
		}
		return GlobalShortcut{
			handle: handle
		}
	}

	fn native_shortcut_state(handle voidptr) ShortcutState {
		return match C.vulpi_shortcut_state(handle) {
			0 { ShortcutState.pending }
			1 { ShortcutState.registered }
			else { ShortcutState.failed }
		}
	}

	fn native_shortcut_take(handle voidptr) bool {
		return C.vulpi_shortcut_take(handle) == 1
	}

	fn native_shortcut_close(handle voidptr) {
		C.vulpi_shortcut_close(handle)
	}
}
