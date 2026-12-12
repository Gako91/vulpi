// Opt-in desktop system tray example: close to tray, restore, and quit.
module main

import vulpi.platform
import vulpi.webview

fn main() {
	platform.require(.tray) or { panic(err) }
	mut view := webview.create(webview.Config{
		title: 'Vulpi Tray Example'
		url:   'about:blank'
	}) or { panic(err) }
	webview.run_with_tray(mut view, webview.TrayConfig{
		tooltip: 'Vulpi Tray Example'
	}) or {
		$if linux {
			if mut view is webview.LinuxWebView {
				view.close()
			}
		} $else $if darwin {
			if mut view is webview.DarwinWebView {
				view.close()
			}
		} $else $if windows {
			if mut view is webview.WindowsWebView {
				view.close()
			}
		}
		panic(err)
	}
}
