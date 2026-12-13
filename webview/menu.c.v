module webview

#include "@VMODROOT/menu_native.h"

@[typedef]
struct C.VulpiMenuEntry {
	parent          int
	kind            int
	enabled         int
	label           &char
	script          &char
	id              &char
	accelerator     &char
	role            int
	checked         int
	is_check        int
	visible         int
	icon_path       &char
	about_app_name  &char
	about_version   &char
	about_copyright &char
	about_website   &char
	about_icon_path &char
}
