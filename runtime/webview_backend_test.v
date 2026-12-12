module runtime

import os
import vulpi.capabilities
import vulpi.ipc
import vulpi.webview

fn test_webview_backend_loads_manifest_and_merges_policy() {
	manifest_json := '{"id":"dev.vulpi.notes","name":"Notes","windows":[{"id":"main","url":"vulpi://app/index.html"}],"allow":[{"window":"main","command":"notes.list","origins":["vulpi://app"]}],"remote":{"allow_remote":true,"navigation_allowlist":["https://docs.vulpi.dev"],"csp":"default-src \'self\' vulpi:"}}'
	mut wb := new_webview_backend(WebviewBackendConfig{
		manifest_json: manifest_json
		assets:        {
			'index.html': '<h1>Notes</h1>'.bytes()
		}
	})!
	assert wb.has_manifest
	assert wb.perms.check('notes.list', 'main', 'vulpi://app')
	assert !wb.perms.check('notes.save', 'main', 'vulpi://app')
	cfg := wb.build_webview_config('Notes', 1024, 768)
	assert cfg.url == 'vulpi://app/index.html'
	assert cfg.app_id == 'dev.vulpi.notes'
	assert cfg.allow_remote_navigation
	assert 'https://docs.vulpi.dev' in cfg.navigation_allowlist
	assert cfg.csp == "default-src 'self' vulpi:"
	assert wb.effective_origin(cfg.url) == 'vulpi://app'

	resp := webview.resolve_protocol_uri('vulpi://app/index.html')!
	assert resp.status == 200
	assert resp.body.bytestr() == '<h1>Notes</h1>'
}

fn test_webview_backend_put_binary_and_command_registration() {
	mut wb := new_webview_backend(WebviewBackendConfig{})!
	wb.register_command('ping', fn (msg ipc.Message) !string {
		return 'pong:${msg.payload}'
	})
	assert wb.router.has_handler('ping')
	uri := wb.put_binary(ipc.BinaryPayload{
		id:        'asset-1'
		mime_type: 'application/octet-stream'
		data:      [u8(9), 8, 7]
	})!
	assert uri == 'vulpi://ipc-bin/asset-1'
	bin_resp := webview.resolve_protocol_uri(uri)!
	assert bin_resp.status == 200
	assert bin_resp.body == [u8(9), 8, 7]
}

fn test_webview_backend_headless_create_window_fails_closed_without_display() {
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
	mut wb := new_webview_backend(WebviewBackendConfig{
		url: 'vulpi://app/'
	})!
	mut app := new_app(AppConfig{
		name:   'Test'
		title:  'Test'
		width:  800
		height: 600
	}, wb)!
	app.run() or {
		$if linux {
			assert err is webview.NoDisplayError
			assert app.state == .init
			return
		} $else {
			_ = err
			return
		}
	}
	$if darwin || windows {
		app.emit('hello', '{"ok":true}')!
		app.shutdown()!
		assert app.state == .stopped
	} $else {
		assert false, 'expected NoDisplayError on headless Linux'
	}
}

fn test_webview_backend_deny_unknown_window_operations() {
	mut wb := new_webview_backend(WebviewBackendConfig{})!
	mut failed := false
	wb.destroy_window(999) or {
		assert err.msg().contains('unknown window id')
		failed = true
	}
	assert failed
	mut nav_failed := false
	wb.navigate(1, 'https://evil.example') or {
		assert err.msg().contains('navigation denied')
		nav_failed = true
	}
	assert nav_failed
	mut grant_check := wb.perms.check('x', 'main', 'vulpi://app')
	assert !grant_check
	wb.grant_capability(capabilities.Capability{
		window:  'main'
		command: 'x'
		scopes:  ['vulpi://app']
	})
	assert wb.perms.check('x', 'main', 'vulpi://app')
}

fn test_webview_backend_track_a_config_and_emit_channel_validation() {
	rules := webview.default_child_frame_block_rules_json()
	mut wb := new_webview_backend(WebviewBackendConfig{
		url:                     'dezapp://localhost/index.html'
		min_width:               600
		min_height:              400
		resizable:               true
		drag_drop_enabled:       false
		automation:              true
		custom_schemes:          ['dezapp', 'asset']
		content_rules_json:      rules
		disable_link_preconnect: true
		disable_webrtc:          true
	})!
	cfg := wb.build_webview_config('Dez', 1024, 768)
	assert cfg.min_width == 600
	assert cfg.min_height == 400
	assert cfg.resizable
	assert !cfg.drag_drop_enabled
	assert cfg.automation
	assert cfg.custom_schemes == ['dezapp', 'asset']
	assert cfg.content_rules_json == rules
	assert cfg.disable_link_preconnect
	assert cfg.disable_webrtc
	cfg.validate()!

	mut empty_ch_failed := false
	wb.emit_channel(0, '', .data, '{}') or { empty_ch_failed = true }
	assert empty_ch_failed

	mut no_win_failed := false
	wb.emit_channel_data(0, 'stream-1', '{"chunk":"hi"}') or { no_win_failed = true }
	assert no_win_failed

	// Regression check: ChannelFrame JS script avoids double-encoded JSON strings.
	frame_json := format_channel_frame_json('stream-1', .data, 1, '{"kind":"chunk","data_b64":"aGk=","bytes":2}')
	assert frame_json == '{"channel_id":"stream-1","event":"channel:stream-1:data","kind":"data","payload":{"bytes":2,"data_b64":"aGk=","kind":"chunk"},"seq":1}'
	emitted_js := webview.bridge_emit_script('channel:stream-1:data', frame_json)
	assert emitted_js == 'window.__vulpi__ && window.__vulpi__.emit("channel:stream-1:data", {"channel_id":"stream-1","event":"channel:stream-1:data","kind":"data","payload":{"bytes":2,"data_b64":"aGk=","kind":"chunk"},"seq":1});'

	// Pre-wrapped ipc.ChannelFrame with JSON object string payload unwraps inner payload cleanly.
	wrapped := ipc.encode_channel_frame(ipc.ChannelFrame{
		channel_id: 'stream-2'
		event:      'channel:stream-2:data'
		kind:       .data
		seq:        4
		payload:    '{"ok":true}'
	})
	unwrapped := format_channel_frame_json('stream-2', .data, 4, wrapped)
	assert unwrapped == '{"channel_id":"stream-2","credits":0,"event":"channel:stream-2:data","kind":"data","payload":{"ok":true},"seq":4}'

	assert wb.gdk_backend(0) != ''
}
