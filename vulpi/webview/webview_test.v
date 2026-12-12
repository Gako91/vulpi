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
			create(Config{}) or {
				$if linux {
					assert err is NoDisplayError, 'expected NoDisplayError, got ${err}'
				} $else {
					assert err is UnsupportedError, 'expected UnsupportedError, got ${err}'
				}
				return
			}
			return error('create should fail without a display')
		}
		return error('ensure_display should fail without a display')
	})!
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
