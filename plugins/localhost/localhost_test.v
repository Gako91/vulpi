module localhost

import net
import os

// test_rejects_non_loopback_hosts ensures 0.0.0.0 and external hosts are denied.
fn test_rejects_non_loopback_hosts() {
	for bad in ['0.0.0.0', '::', '192.168.1.50', 'example.com'] {
		validate_loopback_host(bad) or {
			assert err.msg().contains('non-loopback')
			continue
		}
		assert false, 'expected non-loopback host ${bad} to be denied'
	}
	assert validate_loopback_host('127.0.0.1')! == '127.0.0.1'
	assert validate_loopback_host('localhost')! == '127.0.0.1'
	assert validate_loopback_host('::1')! == '::1'
}

// test_path_canonicalization_and_symlink_escape verifies strict containment.
fn test_path_canonicalization_and_symlink_escape() {
	base := os.join_path(os.temp_dir(), 'vulpi_localhost_test_${os.getpid()}')
	root := os.join_path(base, 'www')
	os.rmdir_all(base) or {}
	defer { os.rmdir_all(base) or {} }
	os.mkdir_all(root)!
	os.write_file(os.join_path(root, 'index.html'), '<h1>hello</h1>')!
	os.write_file(os.join_path(root, 'app.js'), 'console.log(1);')!
	outside := os.join_path(base, 'secret.txt')
	os.write_file(outside, 'secret')!
	$if !windows {
		os.symlink(outside, os.join_path(root, 'leak.txt'))!
	}

	mut srv := new_server(ServerConfig{ root_dir: root })!
	assert srv.resolve_asset_path('/')! == os.real_path(os.join_path(root, 'index.html'))
	assert mime_type_for('app.js') == 'application/javascript; charset=utf-8'

	for bad in ['/../secret.txt', '/%2e%2e/secret.txt', '/%252e%252e/secret.txt'] {
		resp := srv.handle_http_request('GET ${bad} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n')
		assert resp.status_code == 403, 'expected 403 for ${bad}, got ${resp.status_code}'
	}
	$if !windows {
		leak_resp := srv.handle_http_request('GET /leak.txt HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n')
		assert leak_resp.status_code == 403
	}
}

// read_all_response reads until socket EOF.
fn read_all_response(mut conn net.TcpConn) string {
	mut out := []u8{}
	mut buf := []u8{len: 4096}
	for {
		n := conn.read(mut buf) or { break }
		if n <= 0 {
			break
		}
		out << buf[..n]
	}
	return out.bytestr()
}

// test_ephemeral_server_assets_and_oauth_callback exercises real loopback TCP serving.
fn test_ephemeral_server_assets_and_oauth_callback() {
	root := os.join_path(os.temp_dir(), 'vulpi_localhost_live_${os.getpid()}')
	os.rmdir_all(root) or {}
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(root)!
	os.write_file(os.join_path(root, 'index.html'), '<html>ok</html>')!

	mut srv := new_server(ServerConfig{
		root_dir:      root
		callback_path: '/oauth/cb'
	})!
	port := srv.start()!
	defer { srv.stop() or {} }
	assert port > 0
	running_now := srv.is_running()
	assert running_now
	base_url_now := srv.base_url()
	assert base_url_now.contains('127.0.0.1:${port}')

	// Fetch static index over real TCP loopback.
	mut conn1 := net.dial_tcp('127.0.0.1:${port}')!
	conn1.write_string('GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n')!
	resp1 := read_all_response(mut conn1)
	conn1.close() or {}
	assert resp1.contains('200 OK')
	assert resp1.contains('X-Content-Type-Options: nosniff')
	assert resp1.contains('<html>ok</html>')

	// Deliver OAuth callback over real TCP loopback.
	mut conn2 := net.dial_tcp('127.0.0.1:${port}')!
	conn2.write_string('GET /oauth/cb?code=auth123&state=csrf999 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n')!
	resp2 := read_all_response(mut conn2)
	conn2.close() or {}
	assert resp2.contains('200 OK')
	assert resp2.contains('Authentication complete')

	cb := srv.wait_for_callback(1000)!
	assert cb.path == '/oauth/cb'
	assert cb.params['code'] == 'auth123'
	assert cb.params['state'] == 'csrf999'
}
