module webview

$if windows {
	fn C.vulpi_wv2_bounds_get(handle voidptr, x &int, y &int, width &int, height &int, position &int) int
	fn C.vulpi_wv2_bounds_set(handle voidptr, x int, y int, width int, height int, position int) int
}
