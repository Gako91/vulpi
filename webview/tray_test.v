module webview

fn test_tray_defaults_are_valid() {
	TrayConfig{}.validate()!
}

fn test_tray_rejects_bad_icon_names() {
	for name in ['', ' ', '/tmp/icon.png', 'icons\\icon.png', 'bad\x00name'] {
		TrayConfig{ icon_name: name }.validate() or {
			assert err is InvalidConfigError
			continue
		}
		assert false, 'expected InvalidConfigError for bad icon name'
	}
}

fn test_tray_rejects_bad_tooltips() {
	for tooltip in ['', ' ', 'bad\x00tooltip'] {
		TrayConfig{ tooltip: tooltip }.validate() or {
			assert err is InvalidConfigError
			continue
		}
		assert false, 'expected InvalidConfigError for bad tooltip'
	}
}

fn test_tray_closed_view_fails_without_native_calls() {
	$if linux {
		mut view := WebView(LinuxWebView{})
		run_with_tray(mut view, TrayConfig{}) or {
			assert err is BackendError
			return
		}
		assert false, 'expected BackendError on a closed view'
	}
}

fn test_tray_validates_before_native_calls() {
	$if linux {
		mut view := WebView(LinuxWebView{})
		run_with_tray(mut view, TrayConfig{ icon_name: '' }) or {
			assert err is InvalidConfigError
			return
		}
		assert false, 'expected InvalidConfigError before backend access'
	}
}
