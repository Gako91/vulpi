module oauth

// test_rfc7636_s256_vector verifies PKCE S256 challenge derivation against RFC 7636 Appendix B.
fn test_rfc7636_s256_vector() {
	verifier := 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'
	expected := 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM'
	assert compute_s256_challenge(verifier) == expected
}

// test_provider_validation_enforces_https_and_loopback_redirect verifies security rules.
fn test_provider_validation_enforces_https_and_loopback_redirect() {
	// Reject non-HTTPS remote auth endpoint.
	validate_provider_config(ProviderConfig{
		client_id:      'cid'
		auth_endpoint:  'http://auth.example.com/authorize' // DevSkim: ignore DS137138 (negative security test)
		token_endpoint: 'https://auth.example.com/token'
		redirect_uri:   'http://127.0.0.1:4100/callback' // DevSkim: ignore DS137138 (loopback redirect)
	}) or {
		assert err.msg().contains('https://')
		// Reject non-loopback redirect URI.
		validate_provider_config(ProviderConfig{
			client_id:      'cid'
			auth_endpoint:  'https://auth.example.com/authorize'
			token_endpoint: 'https://auth.example.com/token'
			redirect_uri:   'https://evil.example.com/callback'
		}) or {
			assert err.msg().contains('redirect_uri')
			return
		}
		assert false, 'expected non-loopback redirect_uri to fail'
	}
	assert false, 'expected insecure http auth_endpoint to fail'
}

// test_pkce_state_machine_happy_path_and_csrf_rejection tests the full OAuth PKCE flow.
fn test_pkce_state_machine_happy_path_and_csrf_rejection() {
	cfg := ProviderConfig{
		client_id:      'vulpi-desktop'
		auth_endpoint:  'https://accounts.example.com/oauth/authorize'
		token_endpoint: 'https://accounts.example.com/oauth/token'
		redirect_uri:   'http://127.0.0.1:54321/callback' // DevSkim: ignore DS137138 (loopback redirect)
		scopes:         ['openid', 'profile']
	}
	mut flow := new_flow(cfg)!
	assert flow.state == .created
	req := flow.start_authorization()!
	assert flow.state == .awaiting_callback
	assert req.code_challenge_method == 'S256'
	assert req.code_verifier.len == 43
	assert req.state.len >= 32
	assert req.url.contains('code_challenge=${req.code_challenge}')
	assert req.url.contains('code_challenge_method=S256')
	assert req.url.contains('scope=openid+profile') || req.url.contains('scope=openid%20profile')

	cb := flow.handle_callback({
		'code':  'auth-code-99'
		'state': req.state
	})!
	assert cb.code == 'auth-code-99'
	assert flow.state == .code_received
	exch := flow.build_token_exchange()!
	assert exch.grant_type == 'authorization_code'
	assert exch.code_verifier == req.code_verifier
	flow.mark_exchanged()!
	assert flow.state == .exchanged

	// CSRF mismatch fails closed and transitions to .failed.
	mut bad_flow := new_flow(cfg)!
	_ := bad_flow.start_authorization()!
	bad_flow.handle_callback({
		'code':  'stolen'
		'state': 'wrong-state'
	}) or {
		assert err.msg().contains('CSRF')
		assert bad_flow.state == .failed
		return
	}
	assert false, 'expected CSRF state mismatch error'
}
