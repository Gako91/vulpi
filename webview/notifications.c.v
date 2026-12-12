module webview

$if linux {
	#pkgconfig gio-2.0
	#include "@VMODROOT/notifications_native.h"
} $else $if darwin {
	#flag darwin -framework Cocoa -framework UserNotifications
	#include "@VMODROOT/notifications_darwin_shim.m"
} $else $if windows {
	#flag windows -lshell32 -luser32
	#include "@VMODROOT/notifications_native.h"
}

$if linux || darwin || windows {
	fn C.vulpi_notification_show(title &char, body &char) voidptr
	fn C.vulpi_notification_state(handle voidptr) int
	fn C.vulpi_notification_close(handle voidptr)

	fn native_notification_show(opts NotificationOptions) !NotificationTicket {
		handle := C.vulpi_notification_show(opts.title.str, opts.body.str)
		if handle == unsafe { nil } {
			return BackendError{
				message: 'webview: native notification submission failed'
			}
		}
		return NotificationTicket{
			handle: handle
		}
	}

	fn native_notification_state(handle voidptr) NotificationState {
		return match C.vulpi_notification_state(handle) {
			0 { NotificationState.pending }
			1 { NotificationState.submitted }
			else { NotificationState.failed }
		}
	}

	fn native_notification_close(handle voidptr) {
		C.vulpi_notification_close(handle)
	}
}
