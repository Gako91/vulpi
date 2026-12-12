module webview

fn test_credential_rejects_invalid_namespace() {
	CredentialStore{ app_id: 'bad/name' }.get('token') or {
		assert err.msg().contains('identifier')
		return
	}
	assert false
}

fn test_credential_rejects_invalid_key() {
	CredentialStore{ app_id: 'com.example.app' }.get('') or {
		assert err.msg().contains('identifier')
		return
	}
	assert false
}

fn test_credential_rejects_oversized_secret() {
	CredentialStore{ app_id: 'com.example.app' }.set('token', 'x'.repeat(2049)) or {
		assert err.msg().contains('limit')
		return
	}
	assert false
}

fn test_credential_valid_identifiers() {
	CredentialStore{ app_id: 'com.example.app' }.validate('token_1')!
}
