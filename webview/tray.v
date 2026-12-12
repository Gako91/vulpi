// Native, opt-in system tray integration for an existing system webview.
module webview

// TrayConfig configures the native status icon. It does not grant any
// capability to web content. Only the native application can opt in.
// It can be supplied as trailing arguments or an explicit TrayConfig.
@[params]
pub struct TrayConfig {
pub:
	// icon_name selects a GTK theme icon, macOS symbol/image, or Windows
	// stock icon. The default selects an application icon on every OS.
	icon_name string = 'application-x-executable'
	// tooltip describes the application when hovering over the icon.
	tooltip string = 'Vulpi'
}

// validate rejects empty icon names and NUL bytes before calling native APIs.
pub fn (cfg TrayConfig) validate() ! {
	if cfg.icon_name.trim_space() == '' || cfg.icon_name.contains('\x00')
		|| cfg.icon_name.contains('/') || cfg.icon_name.contains('\\') {
		return InvalidConfigError{
			message: 'webview: tray requires a non-empty icon name, not a path'
		}
	}
	if cfg.tooltip.trim_space() == '' || cfg.tooltip.contains('\x00') {
		return InvalidConfigError{
			message: 'webview: tray requires a non-empty tooltip without NUL bytes'
		}
	}
}

// run_with_tray runs an existing webview with an opt-in native tray,
// blocking on the main thread until Quit or normal window close.
// Use `run_with_tray(mut view, tooltip: 'My app')` or pass a TrayConfig.
// Closing hides the window only when a usable tray is available.
// Show restores the window; Quit closes the view. On Linux a missing
// tray host falls back to normal close. On successful return the view
// is closed; on setup failure it remains owned by the caller.
// Unknown backends return UnsupportedError.
pub fn run_with_tray(mut view WebView, cfg TrayConfig) ! {
	cfg.validate()!
	$if linux {
		if mut view is LinuxWebView {
			view.run_tray(cfg)!
			return
		}
	} $else $if darwin {
		if mut view is DarwinWebView {
			view.run_tray(cfg)!
			return
		}
	} $else $if windows {
		if mut view is WindowsWebView {
			view.run_tray(cfg)!
			return
		}
	}
	return UnsupportedError{
		message: 'webview: system tray requires a supported desktop backend'
	}
}
