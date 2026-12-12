module webview

$if darwin {
	#flag darwin -framework Cocoa
	#include "@VMODROOT/deep_links_darwin.h"

	fn C.vulpi_deep_link_open() voidptr
	fn C.vulpi_deep_link_take(handle voidptr) &char
	fn C.vulpi_deep_link_free(value &char)
	fn C.vulpi_deep_link_close(handle voidptr)

	fn native_deep_link_inbox() !DeepLinkInbox {
		handle := C.vulpi_deep_link_open()
		if handle == unsafe { nil } {
			return error('deep link: native receiver could not be installed')
		}
		return DeepLinkInbox{
			handle: handle
		}
	}

	fn native_deep_link_take(handle voidptr) ?string {
		unsafe {
			value := C.vulpi_deep_link_take(handle)
			if value == nil {
				return none
			}
			defer { C.vulpi_deep_link_free(value) }
			return value.vstring().clone()
		}
	}

	fn native_deep_link_close(handle voidptr) {
		C.vulpi_deep_link_close(handle)
	}
}
