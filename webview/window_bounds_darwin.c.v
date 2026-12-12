module webview

$if darwin {
	fn C.vulpi_darwin_bounds_get(handle voidptr, x &int, y &int, width &int, height &int, position &int) int
	fn C.vulpi_darwin_bounds_set(handle voidptr, x int, y int, width int, height int, position int) int
}
