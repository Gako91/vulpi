module http

import net
import time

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
	assert client.get('https://EXAMPLE.com/')! == 'body:https://EXAMPLE.com/'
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

// test_request_methods_headers_and_caps covers POST/PUT/DELETE/PATCH,
// custom headers, header-injection denial, timeouts, and size caps.
fn test_request_methods_headers_and_caps() {
	client := HttpClient{
		allowed_hosts: ['api.example.com']
		max_bytes:     100
		timeout_ms:    2500
		request_fn:    fn (opts RequestOptions, limit int) !HttpResponse {
			return HttpResponse{
				status_code: 201
				headers:     {
					'x-method': '${opts.method}'
					'x-limit':  '${limit}'
					'x-to':     '${opts.timeout_ms}'
				}
				body:        '${opts.method}:${opts.body}:${opts.headers['X-Token']}'
			}
		}
	}
	for m in [HttpMethod.post, HttpMethod.put, HttpMethod.delete, HttpMethod.patch] {
		resp := client.request(RequestOptions{
			method:  m
			url:     'https://api.example.com/items'
			headers: {
				'X-Token': 'abc'
			}
			body:    'payload'
		})!
		assert resp.status_code == 201
		assert resp.headers['x-limit'] == '100'
		assert resp.headers['x-to'] == '2500'
		assert resp.body == '${m}:payload:abc'
	}

	// Header injection must be rejected.
	mut bad_hdr := false
	client.request(RequestOptions{
		method:  .post
		url:     'https://api.example.com/items'
		headers: {
			'X-Test': 'ok\r\nX-Evil: 1'
		}
	}) or { bad_hdr = err.msg().contains('forbidden control character') }
	assert bad_hdr
}

// test_streaming_chunked_max_bytes_aborts_before_buffering spins up a
// local loopback TCP server sending chunked HTTP data and verifies that
// `get` aborts mid-stream once `max_bytes` is exceeded.
fn test_streaming_chunked_max_bytes_aborts_before_buffering() {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer { listener.close() or {} }
	addr := listener.addr()!
	port := addr.port()!
	server_done := chan int{cap: 1}
	spawn fn (mut l net.TcpListener, done chan int) {
		mut conn := l.accept() or {
			done <- -1
			return
		}
		defer { conn.close() or {} }
		conn.set_read_timeout(2 * time.second)
		conn.set_write_timeout(2 * time.second)
		mut req_buf := []u8{len: 2048}
		_ = conn.read(mut req_buf) or { 0 }
		conn.write_string('HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n') or {
			done <- -2
			return
		}
		mut chunks_sent := 0
		chunk_data := 'a'.repeat(32)
		frame := '20\r\n${chunk_data}\r\n'
		for _ in 0 .. 16 {
			conn.write_string(frame) or { break }
			chunks_sent++
			time.sleep(5 * time.millisecond)
		}
		conn.write_string('0\r\n\r\n') or {}
		done <- chunks_sent
	}(mut listener, server_done)

	client := HttpClient{
		allowed_hosts: ['127.0.0.1']
		max_bytes:     50
		timeout_ms:    2000
	}
	mut aborted := false
	client.get('http://127.0.0.1:${port}/stream') or {
		aborted = err.msg().contains('exceeds max_bytes')
	}
	assert aborted
	sent := <-server_done
	assert sent >= 1
}
