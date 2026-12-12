// Native, opt-in system tray integration for an existing system webview.
module webview

// TrayConfig configures the native status icon. It does not grant any
// capability to web content. Only the native application can opt in.
pub struct TrayConfig {
pub:
	// icon_name is a GTK theme icon name, not a file path.
	icon_name string = 'application-x-executable'
	// tooltip describes the application when hovering over the icon.
	tooltip string = 'Vulpi'
}

// validate rejects empty icon names and NUL bytes before calling native APIs.
pub fn (cfg TrayConfig) validate() ! {
	if cfg.icon_name.trim_space() == '' || cfg.icon_name.contains('\x00')
		|| cfg.icon_name.contains('/') || cfg.icon_name.contains('\\') {
		return InvalidConfigError{
			message: 'webview: tray requires a non-empty theme icon name, not a path'
		}
	}
	if cfg.tooltip.trim_space() == '' || cfg.tooltip.contains('\x00') {
		return InvalidConfigError{
			message: 'webview: tray requires a non-empty tooltip without NUL bytes'
		}
	}
}

// run_with_tray runs an existing webview with an opt-in native tray on
// Linux, blocking on the main thread until Quit or normal window close.
// Closing hides the window only while a tray host has embedded the icon.
// Clicking the icon or Show restores the window; Quit closes the view.
// If the host disappears while hidden, the window is restored.
// On successful return the view is closed. On setup failure it remains
// owned by the caller. Other backends return UnsupportedError.
pub fn run_with_tray(mut view WebView, cfg TrayConfig) ! {
	cfg.validate()!
	$if linux {
		if mut view is LinuxWebView {
			view.run_tray(cfg)!
			return
		}
	}
	return UnsupportedError{
		message: 'webview: system tray currently requires the Linux GTK backend'
	}
}
