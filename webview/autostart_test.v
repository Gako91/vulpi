module webview

fn test_autostart_valid_app_identifier() {
	Autostart{ app_id: 'com.example.app' }.validate()!
}

fn test_autostart_invalid_identifier_is_rejected_before_native_call() {
	for id in ['', '../app', 'com..app', 'com.Example.app', 'com.example/app'] {
		Autostart{ app_id: id }.state() or {
			assert err.msg().contains('autostart:')
			continue
		}
		assert false
	}
}
