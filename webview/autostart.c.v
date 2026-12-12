module webview

$if linux {
	#pkgconfig gio-2.0
	#include "@VMODROOT/autostart_native.h"
} $else $if darwin {
	#flag darwin -framework Cocoa -framework ServiceManagement
	#include "@VMODROOT/autostart_native.h"
} $else $if windows {
	#flag windows -ladvapi32
	#include "@VMODROOT/autostart_native.h"
}

$if linux || darwin || windows {
	fn C.vulpi_autostart(app &char, operation int) int

	fn native_autostart(app string, operation int) !AutostartState {
		return match C.vulpi_autostart(app.str, operation) {
			0 { AutostartState.disabled }
			1 { AutostartState.enabled }
			2 { AutostartState.requires_approval }
			else {
				error('autostart: startup registration unavailable, failed or belongs to another executable')
			}
		}
	}
}
