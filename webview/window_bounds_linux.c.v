module webview

$if linux {
	#include "@VMODROOT/window_bounds_linux.h"

	fn C.vulpi_gtk_bounds_get(handle voidptr, x &i32, y &i32, width &i32, height &i32, position &i32) int
	fn C.vulpi_gtk_bounds_set(handle voidptr, x int, y int, width int, height int, position int) int
}
