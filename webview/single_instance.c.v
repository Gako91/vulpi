module webview

$if linux || darwin || windows {
	#include "@VMODROOT/single_instance_native.h"

	fn C.vulpi_instance_claim(app &char, status &i32) voidptr
	fn C.vulpi_instance_close(handle voidptr)

	fn native_instance_claim(app_id string) !InstanceClaim {
		mut status := i32(-1)
		handle := C.vulpi_instance_claim(app_id.str, &status)
		if handle != unsafe { nil } {
			return InstanceClaim{
				acquired: true
				guard:    InstanceGuard{
					handle: handle
				}
			}
		}
		if status == 0 {
			return InstanceClaim{}
		}
		return error('single instance: native lock unavailable')
	}

	fn native_instance_close(handle voidptr) {
		C.vulpi_instance_close(handle)
	}
}
