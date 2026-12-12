module webview

$if linux {
	#pkgconfig gtk+-3.0
	#include "@VMODROOT/dialogs_native.h"
} $else $if darwin {
	#flag darwin -framework Cocoa
	#include "@VMODROOT/dialogs_native.h"
} $else $if windows {
	#flag windows -lole32 -luuid -luser32
	#include "@VMODROOT/dialogs_native.h"
}

$if linux || darwin || windows {
	fn C.vulpi_dialog_pick(kind int, title &char, status &i32) &char
	fn C.vulpi_dialog_free(text &char)

	fn native_pick_path(opts DialogOptions) !DialogResult {
		mut status := i32(-1)
		unsafe {
			text := C.vulpi_dialog_pick(int(opts.kind), opts.title.str, &status)
			if text != nil {
				defer { C.vulpi_dialog_free(text) }
				return DialogResult{
					path: text.vstring().clone()
				}
			}
		}
		if status == 0 {
			return DialogResult{
				cancelled: true
			}
		}
		return BackendError{
			message: 'webview: native file dialog failed'
		}
	}
}
