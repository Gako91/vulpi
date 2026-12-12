module http

// fake_ok returns a small body that names the fetched URL.
fn fake_ok(url string) !string {
	return 'body:${url}'
}

// fake_big returns a five-byte body for size-cap tests.
fn fake_big(_url string) !string {
	return '12345'
}

// fake_fail always fails, like a network error would.
fn fake_fail(_url string) !string {
	return error('fake fetch failed')
}

// test_https_success_via_fake_fetcher covers the happy path.
fn test_https_success_via_fake_fetcher() {
	client := HttpClient{
		allowed_hosts: ['example.com']
		fetch:         fake_ok
	}
	assert client.get('https://example.com/path?q=1')! == 'body:https://example.com/path?q=1'
	// Host matching is exact but case-insensitive.
	assert client.get('https://EXAMPLE.com/')! == 'body:https://EXAMPLE.com/'
	// A port is not part of the host match.
	assert client.get('https://example.com:8443/')! == 'body:https://example.com:8443/'
	assert client.allows_host('Example.COM')
	assert !client.allows_host('sub.example.com')
	assert !client.allows_host('*.example.com')
}

// test_http_localhost_allowed covers the plain-http localhost exception.
fn test_http_localhost_allowed() {
	client := HttpClient{
		allowed_hosts: ['localhost', '127.0.0.1']
		fetch:         fake_ok
	}
	assert client.get('http://localhost:8080/x')! == 'body:http://localhost:8080/x'
	assert client.get('http://127.0.0.1/x')! == 'body:http://127.0.0.1/x'
}

// test_rejects_http_non_localhost covers scheme denial.
fn test_rejects_http_non_localhost() {
	client := HttpClient{
		allowed_hosts: ['example.com']
		fetch:         fake_ok
	}
	client.get('http://example.com/') or {
		assert err.msg().contains('plain http denied')
		client.get('ftp://example.com/') or {
			assert err.msg().contains('scheme denied')
			return
		}
		assert false, 'expected scheme to be denied'
	}
	assert false, 'expected plain http to be denied'
}

// test_rejects_host_not_allowed covers allowlist denial.
fn test_rejects_host_not_allowed() {
	client := HttpClient{
		allowed_hosts: ['example.com']
		fetch:         fake_ok
	}
	client.get('https://other.com/') or {
		assert err.msg().contains('host not allowed')
		return
	}
	assert false, 'expected host to be denied'
}

// test_empty_allowlist_denies_all covers deny-by-default.
fn test_empty_allowlist_denies_all() {
	client := HttpClient{
		fetch: fake_ok
	}
	client.get('https://example.com/') or {
		assert err.msg().contains('host not allowed')
		no_fetch := new_client([])
		no_fetch.get('https://localhost/') or {
			assert err.msg().contains('host not allowed')
			return
		}
		assert false, 'expected empty allowlist to deny localhost too'
	}
	assert false, 'expected empty allowlist to deny all'
}

// test_rejects_credentials_and_fragments covers URL hygiene denial.
fn test_rejects_credentials_and_fragments() {
	client := HttpClient{
		allowed_hosts: ['example.com']
		fetch:         fake_ok
	}
	client.get('https://user:pass@example.com/') or {
		assert err.msg().contains('credentials denied')
		client.get('https://example.com/#frag') or {
			assert err.msg().contains('fragment denied')
			client.get('https://example.com/#') or {
				assert err.msg().contains('fragment denied')
				return
			}
			assert false, 'expected empty fragment to be denied'
		}
		assert false, 'expected fragment to be denied'
	}
	assert false, 'expected credentials to be denied'
}

// test_size_cap covers the response body size limit.
fn test_size_cap() {
	client := HttpClient{
		allowed_hosts: ['example.com']
		max_bytes:     4
		fetch:         fake_big
	}
	client.get('https://example.com/') or {
		assert err.msg().contains('exceeds max_bytes')
		exact := HttpClient{
			allowed_hosts: ['example.com']
			max_bytes:     5
			fetch:         fake_big
		}
		assert exact.get('https://example.com/')! == '12345'
		assert default_max_bytes >= 1024 * 1024
		return
	}
	assert false, 'expected oversize body to be denied'
}

// test_fetch_error_propagates covers fetcher failure.
fn test_fetch_error_propagates() {
	client := HttpClient{
		allowed_hosts: ['example.com']
		fetch:         fake_fail
	}
	client.get('https://example.com/') or {
		assert err.msg().contains('fake fetch failed')
		return
	}
	assert false, 'expected fetch error to propagate'
}
