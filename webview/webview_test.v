module webview

import os

// test_config_defaults_are_valid checks default Config passes validation.
fn test_config_defaults_are_valid() {
	cfg := Config{}
	cfg.validate()!
	assert cfg.width == 1024
	assert cfg.height == 768
	assert cfg.title == 'Vulpi'
}

// test_config_rejects_bad_width checks width bounds.
fn test_config_rejects_bad_width() {
	Config{ width: 0 }.validate() or {
		assert err is InvalidConfigError
		assert err.msg().contains('width')
		return
	}
	assert false, 'expected InvalidConfigError for width 0'
}

// test_config_rejects_bad_height checks height bounds.
fn test_config_rejects_bad_height() {
	Config{ height: -1 }.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false, 'expected InvalidConfigError for height -1'
}

// test_config_rejects_bad_url_scheme checks deny-by-default URL schemes.
fn test_config_rejects_bad_url_scheme() {
	Config{ url: 'javascript:alert(1)' }.validate() or {
		assert err is InvalidConfigError
		assert err.msg().contains('scheme')
		return
	}
	assert false, 'expected InvalidConfigError for javascript: url'
}

// test_config_accepts_allowed_urls checks allowed schemes pass.
fn test_config_accepts_allowed_urls() {
	Config{ url: 'https://example.com' }.validate()!
	Config{ url: 'http://localhost:8080/index.html' }.validate()!
	Config{ url: 'file:///tmp/index.html' }.validate()!
	Config{ url: 'about:blank' }.validate()!
	validate_url('https://example.com/path?q=1')!
}

// test_validate_url_rejects_empty_and_relative checks relative URLs fail.
fn test_validate_url_rejects_relative() {
	validate_url('/relative/path') or {
		assert err is InvalidConfigError
		return
	}
	assert false, 'expected InvalidConfigError for relative url'
}

// test_error_types_carry_msg_and_code checks typed errors implement IError.
fn test_error_types_carry_msg_and_code() {
	unsupported := unsupported_error('plan9')
	assert unsupported.msg().contains('unsupported platform')
	assert unsupported.msg().contains('plan9')
	assert unsupported.code() == 1
	assert NoDisplayError{ message: 'no display' }.code() == 2
	assert InvalidConfigError{ message: 'bad' }.code() == 3
	assert BackendError{ message: 'boom' }.code() == 4
}

// with_no_display clears display env vars, runs `f`, and restores them.
fn with_no_display(f fn () !) ! {
	old_display := os.getenv_opt('DISPLAY') or { '' }
	old_wayland := os.getenv_opt('WAYLAND_DISPLAY') or { '' }
	had_display := os.getenv_opt('DISPLAY') != none
	had_wayland := os.getenv_opt('WAYLAND_DISPLAY') != none
	os.setenv('DISPLAY', '', true)
	os.setenv('WAYLAND_DISPLAY', '', true)
	defer {
		if had_display {
			os.setenv('DISPLAY', old_display, true)
		} else {
			os.unsetenv('DISPLAY')
		}
		if had_wayland {
			os.setenv('WAYLAND_DISPLAY', old_wayland, true)
		} else {
			os.unsetenv('WAYLAND_DISPLAY')
		}
	}
	f()!
}

// test_create_without_display_returns_typed_error_not_crash checks the
// headless path: with no DISPLAY, create returns NoDisplayError on Linux
// and UnsupportedError elsewhere, and never reaches GTK / a GUI.
fn test_create_without_display_returns_typed_error() {
	with_no_display(fn () ! {
		assert !has_display()
		ensure_display() or {
			assert err is NoDisplayError
			assert err.msg().contains('no display')
			mut view := create() or {
				$if linux || darwin {
					assert err is NoDisplayError, 'expected NoDisplayError, got ${err}'
				} $else $if windows {
					// Windows has no DISPLAY contract; WebView2 creation
					// fails with a typed BackendError when no runtime is present.
					assert err is BackendError, 'expected BackendError, got ${err}'
				} $else {
					assert err is UnsupportedError, 'expected UnsupportedError, got ${err}'
				}
				return
			}
			$if darwin {
				// macOS runners have a live WindowServer even with DISPLAY
				// cleared, so creation may succeed; close without run().
				if mut view is DarwinWebView {
					view.close()
				}
				return
			} $else $if windows {
				// Windows runners have a desktop and Evergreen runtime,
				// so creation may succeed; close without run().
				if mut view is WindowsWebView {
					view.close()
				}
				return
			} $else {
				return error('create should fail without a display')
			}
		}
		return error('ensure_display should fail without a display')
	})!
}

// test_bridge_script_returns_constant checks bridge_script is bridge_script_source.
fn test_bridge_script_returns_constant() {
	assert bridge_script() == bridge_script_source
	assert bridge_script().len > 0
}

// test_bridge_script_defines_vulpi_global checks the JS global shape.
fn test_bridge_script_defines_vulpi_global() {
	script := bridge_script()
	assert script.contains('window.__vulpi__')
	assert script.contains('__vulpi__')
	assert script.contains('function invoke(command, args)')
	assert script.contains('function listen(event, callback)')
	assert script.contains('function emit(event, payload)')
	assert script.contains('function cleanup()')
}

// test_bridge_script_posts_via_message_handlers checks the transport.
fn test_bridge_script_posts_via_message_handlers() {
	script := bridge_script()
	assert script.contains('window.webkit.messageHandlers')
	assert script.contains('messageHandlers')
	assert script.contains('handlers.vulpi')
	assert script.contains('postMessage(JSON.stringify(message))')
}

// test_bridge_script_message_shape checks the JSON wire format fields.
fn test_bridge_script_message_shape() {
	script := bridge_script()
	assert script.contains('id: id')
	assert script.contains('command: command')
	assert script.contains('payload: payload')
	assert script.contains('JSON.stringify')
}

// test_bridge_script_has_no_dynamic_code_execution checks the script
// never evaluates arbitrary code supplied as a string.
fn test_bridge_script_has_no_dynamic_code_execution() {
	script := bridge_script()
	assert !script.contains('eval(')
	assert !script.contains('eval (')
	assert !script.contains('Function(')
	assert !script.contains('new Function')
	assert !script.contains('setTimeout("')
	assert !script.contains("setTimeout('")
	assert !script.contains('document.write')
}

// test_bridge_noop_handler_is_safe checks the native callback drops
// nil input without touching GTK or WebKitGTK.
fn test_bridge_noop_handler_is_safe() {
	$if linux {
		unsafe {
			on_script_message_received(nil, nil, nil)
		}
	}
	$if darwin {
		unsafe {
			on_darwin_script_message(nil, nil)
		}
	}
	$if windows {
		unsafe {
			on_windows_script_message(nil, nil)
		}
	}
	assert bridge_handler_name == 'vulpi'
}

// test_create_validates_config_before_display_check checks validation wins.
fn test_create_validates_config_before_display_check() {
	with_no_display(fn () ! {
		create(Config{ width: 0 }) or {
			assert err is InvalidConfigError
			return
		}
		return error('create should reject invalid config')
	})!
}

// test_create_short_syntax_validates_before_native_calls verifies that
// named trailing arguments are accepted and use the same validation.
fn test_create_short_syntax_validates_before_native_calls() {
	create(title: 'Short syntax', url: 'about:blank', width: 0) or {
		assert err is InvalidConfigError
		assert err.msg().contains('width')
		return
	}
	assert false, 'expected invalid width before native access'
}
