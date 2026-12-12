module webview

import vulpi.ipc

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

fn closed_tray_test_view() WebView {
	$if linux {
		return WebView(LinuxWebView{
			bridge_ctx: &BridgeContext{
				router: &ipc.Router{}
			}
			closed:     true
		})
	} $else $if darwin {
		return WebView(DarwinWebView{
			bridge_ctx: &BridgeContext{
				router: &ipc.Router{}
			}
			closed:     true
		})
	} $else $if windows {
		return WebView(WindowsWebView{
			bridge_ctx: &BridgeContext{
				router: &ipc.Router{}
			}
			closed:     true
		})
	} $else {
		panic('tray test requires a desktop target')
	}
}

fn test_tray_closed_view_fails_without_native_calls() {
	$if linux || darwin || windows {
		mut view := closed_tray_test_view()
		run_with_tray(mut view) or {
			assert err is BackendError
			return
		}
		assert false, 'expected BackendError on a closed view'
	}
}

fn test_tray_validates_before_native_calls() {
	$if linux || darwin || windows {
		mut view := closed_tray_test_view()
		run_with_tray(mut view, icon_name: '') or {
			assert err is InvalidConfigError
			return
		}
		assert false, 'expected InvalidConfigError before backend access'
	}
}

// test_tray_explicit_config_is_still_accepted covers existing callers.
fn test_tray_explicit_config_is_still_accepted() {
	$if linux || darwin || windows {
		mut view := closed_tray_test_view()
		cfg := TrayConfig{
			tooltip: 'Explicit config'
		}
		run_with_tray(mut view, cfg) or {
			assert err is BackendError
			return
		}
		assert false, 'expected BackendError on a closed view'
	}
}
