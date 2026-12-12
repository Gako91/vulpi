module webview

#include "@VMODROOT/menu_native.h"

@[typedef]
struct C.VulpiMenuEntry {
	parent  int
	kind    int
	enabled int
	label   &char
	script  &char
}
