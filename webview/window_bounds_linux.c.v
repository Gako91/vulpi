module webview

$if linux {
	#include "@VMODROOT/window_bounds_linux.h"

	fn C.vulpi_gtk_bounds_get(handle voidptr, x &int, y &int, width &int, height &int, position &int) int
	fn C.vulpi_gtk_bounds_set(handle voidptr, x int, y int, width int, height int, position int) int
}
