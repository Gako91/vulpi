// Module vulpi.plugins.localhost provides an explicitly loopback-bound,
// capability-gated local HTTP asset and OAuth callback server for Vulpi.
//
// Security guarantees:
//   - Only loopback bind addresses (`127.0.0.1`, `::1`, `localhost`) are accepted.
//   - Ephemeral port `0` (`127.0.0.1:0`) is used by default to avoid port collisions.
//   - All asset paths are strictly canonicalized (rejecting null bytes,
//     `..` segments, URI-encoded traversal, and symlinks escaping `root_dir`).
//   - Responses include `X-Content-Type-Options: nosniff` and `Cache-Control: no-store`.
module localhost

import net
import os
import sync
import time

// max_request_bytes_default caps an incoming HTTP request header/line read.
pub const max_request_bytes_default = 65536

// CallbackCapture records one HTTP request received on an OAuth callback path.
pub struct CallbackCapture {
pub:
	// path is the request path without query string (for example `/callback`).
	path string
	// raw_query is the raw query string without leading `?`.
	raw_query string
	// params holds URL-decoded query key/value pairs.
	params map[string]string
}

// ServerConfig configures a loopback `Server`.
pub struct ServerConfig {
pub:
	// root_dir is the optional filesystem root for serving static assets.
	root_dir string
	// index_file is the fallback index filename when requesting `/`.
	index_file string = 'index.html'
	// host is the bind host (loopback only: `127.0.0.1`, `::1`, or `localhost`).
	host string = '127.0.0.1'
	// port is the TCP port (`0` selects an OS-assigned ephemeral port).
	port u16
	// callback_path is the URL path that captures OAuth loopback callbacks.
	callback_path string = '/callback'
	// read_timeout_ms bounds client socket reads in milliseconds.
	read_timeout_ms int = 5000
	// max_request_bytes bounds the maximum accepted request header size.
	max_request_bytes int = max_request_bytes_default
}

// HttpResponseData represents an HTTP response produced by `handle_http_request`.
pub struct HttpResponseData {
pub:
	// status_code is the HTTP status code (e.g. 200, 403, 404, 405).
	status_code int
	// status_text is the HTTP reason phrase.
	status_text string
	// content_type is the MIME Content-Type header value.
	content_type string
	// body holds the response payload bytes.
	body []u8
}

// Server is a loopback-bound local HTTP server for assets and OAuth callbacks.
pub struct Server {
pub:
	// config is the validated server configuration.
	config ServerConfig
mut:
	mu        sync.Mutex
	listener  &net.TcpListener = unsafe { nil }
	bound     u16
	running   bool
	stopping  bool
	worker    thread
	callbacks []CallbackCapture
	root_real string
}

// validate_loopback_host verifies that `host` resolves strictly to loopback.
pub fn validate_loopback_host(host string) !string {
	trimmed := host.trim_space().to_lower()
	if trimmed == '127.0.0.1' || trimmed == 'localhost' {
		return '127.0.0.1'
	}
	if trimmed == '::1' || trimmed == '[::1]' {
		return '::1'
	}
	return error('vulpi.plugins.localhost: non-loopback bind host "${host}" is denied')
}

// new_server validates `cfg` and constructs a stopped loopback `Server`.
pub fn new_server(cfg ServerConfig) !&Server {
	bind_host := validate_loopback_host(if cfg.host == '' { '127.0.0.1' } else { cfg.host })!
	mut root_real := ''
	if cfg.root_dir.trim_space() != '' {
		if !os.is_dir(cfg.root_dir) {
			return error('vulpi.plugins.localhost: root_dir "${cfg.root_dir}" does not exist or is not a directory')
		}
		root_real = os.real_path(cfg.root_dir)
	}
	norm_cb := if cfg.callback_path == '' {
		'/callback'
	} else if cfg.callback_path.starts_with('/') {
		cfg.callback_path
	} else {
		'/${cfg.callback_path}'
	}
	return &Server{
		config:    ServerConfig{
			root_dir:          cfg.root_dir
			index_file:        if cfg.index_file == '' { 'index.html' } else { cfg.index_file }
			host:              bind_host
			port:              cfg.port
			callback_path:     norm_cb
			read_timeout_ms:   if cfg.read_timeout_ms > 0 { cfg.read_timeout_ms } else { 5000 }
			max_request_bytes: if cfg.max_request_bytes > 0 {
				cfg.max_request_bytes
			} else {
				max_request_bytes_default
			}
		}
		root_real: root_real
	}
}

// start binds the loopback listener (using an ephemeral port when `port == 0`)
// and starts the background accept loop.
pub fn (mut s Server) start() !u16 {
	s.mu.lock()
	if s.running {
		p := s.bound
		s.mu.unlock()
		return p
	}
	family := if s.config.host == '::1' { net.AddrFamily.ip6 } else { net.AddrFamily.ip }
	bind_addr := if s.config.host == '::1' {
		'[::1]:${s.config.port}'
	} else {
		'${s.config.host}:${s.config.port}'
	}
	mut ln := net.listen_tcp(family, bind_addr)!
	ln.set_accept_timeout(50 * time.millisecond)
	addr := ln.addr()!
	bound_port := addr.port()!
	s.listener = ln
	s.bound = bound_port
	s.running = true
	s.stopping = false
	s.mu.unlock()
	s.worker = spawn s.serve_loop()
	return bound_port
}

// stop signals the server to stop, closes the listener, and waits for shutdown.
pub fn (mut s Server) stop() ! {
	s.mu.lock()
	if !s.running {
		s.mu.unlock()
		return
	}
	s.stopping = true
	mut ln := s.listener
	s.mu.unlock()
	if !isnil(ln) {
		ln.close() or {}
	}
	s.worker.wait()
	s.mu.lock()
	s.running = false
	s.listener = unsafe { nil }
	s.mu.unlock()
}

// is_running reports whether the loopback server is actively listening.
pub fn (mut s Server) is_running() bool {
	s.mu.lock()
	defer { s.mu.unlock() }
	return s.running
}

// port returns the bound TCP port (`0` before `start()`).
pub fn (mut s Server) port() u16 {
	s.mu.lock()
	defer { s.mu.unlock() }
	return s.bound
}

// base_url returns the loopback `http://127.0.0.1:<port>` base URL.
pub fn (mut s Server) base_url() string {
	p := s.port()
	host := if s.config.host == '::1' { '[::1]' } else { s.config.host }
	return 'http://${host}:${p}' // DevSkim: ignore DS137138 (loopback-only local server)
}

// callbacks returns a snapshot of captured OAuth callback requests.
pub fn (mut s Server) captured_callbacks() []CallbackCapture {
	s.mu.lock()
	defer { s.mu.unlock() }
	return s.callbacks.clone()
}

// wait_for_callback waits up to `timeout_ms` for an OAuth callback request.
pub fn (mut s Server) wait_for_callback(timeout_ms int) !CallbackCapture {
	deadline := time.now().add(time.Duration(timeout_ms) * time.millisecond)
	for {
		s.mu.lock()
		if s.callbacks.len > 0 {
			cap := s.callbacks[0]
			s.callbacks.delete(0)
			s.mu.unlock()
			return cap
		}
		running := s.running
		s.mu.unlock()
		if !running {
			return error('vulpi.plugins.localhost: server stopped before callback arrived')
		}
		if time.now() >= deadline {
			return error('vulpi.plugins.localhost: timed out waiting for OAuth callback')
		}
		time.sleep(10 * time.millisecond)
	}
}

// serve_loop accepts and handles incoming loopback connections until stopped.
fn (mut s Server) serve_loop() {
	for {
		s.mu.lock()
		stopping := s.stopping
		mut ln := s.listener
		s.mu.unlock()
		if stopping || isnil(ln) {
			break
		}
		mut conn := ln.accept() or { continue }
		s.handle_connection(mut conn)
	}
}

// handle_connection reads one HTTP request from `conn` and writes the response.
fn (mut s Server) handle_connection(mut conn net.TcpConn) {
	defer { conn.close() or {} }
	conn.set_read_timeout(time.Duration(s.config.read_timeout_ms) * time.millisecond)
	conn.set_write_timeout(time.Duration(s.config.read_timeout_ms) * time.millisecond)
	mut buf := []u8{len: s.config.max_request_bytes}
	n := conn.read(mut buf) or { return }
	if n <= 0 {
		return
	}
	raw := buf[..n].bytestr()
	resp := s.handle_http_request(raw)
	header := 'HTTP/1.1 ${resp.status_code} ${resp.status_text}\r\n' +
		'Content-Type: ${resp.content_type}\r\n' +
		'Content-Length: ${resp.body.len}\r\n' +
		'X-Content-Type-Options: nosniff\r\n' +
		'Cache-Control: no-store\r\n' +
		'Connection: close\r\n\r\n'
	if resp.body.len > 0 && !raw.starts_with('HEAD ') {
		mut full := []u8{cap: header.len + resp.body.len}
		full << header.bytes()
		full << resp.body
		conn.write(full) or {}
		return
	}
	conn.write_string(header) or {}
}

// handle_http_request routes a raw HTTP/1.1 request string cleanly.
pub fn (mut s Server) handle_http_request(raw string) HttpResponseData {
	first_line := raw.all_before('\r\n').all_before('\n').trim_space()
	parts := first_line.split(' ')
	if parts.len < 2 {
		return text_response(400, 'Bad Request', 'bad request')
	}
	method := parts[0].to_upper()
	target := parts[1]
	if method != 'GET' && method != 'HEAD' {
		return text_response(405, 'Method Not Allowed', 'method not allowed')
	}
	path_part, raw_query := split_target(target)
	if path_part == s.config.callback_path {
		params := parse_query_params(raw_query)
		s.mu.lock()
		s.callbacks << CallbackCapture{
			path:      path_part
			raw_query: raw_query
			params:    params
		}
		s.mu.unlock()
		html := '<!doctype html><html><body><h1>Authentication complete</h1><p>You may close this window.</p></body></html>'
		return HttpResponseData{
			status_code:  200
			status_text:  'OK'
			content_type: 'text/html; charset=utf-8'
			body:         html.bytes()
		}
	}
	if s.root_real == '' {
		return text_response(404, 'Not Found', 'not found')
	}
	resolved := s.resolve_asset_path(path_part) or {
		msg := err.msg()
		if msg.contains('traversal') || msg.contains('escapes') {
			return text_response(403, 'Forbidden', 'forbidden')
		}
		return text_response(404, 'Not Found', 'not found')
	}
	data := os.read_bytes(resolved) or {
		return text_response(404, 'Not Found', 'not found')
	}
	return HttpResponseData{
		status_code:  200
		status_text:  'OK'
		content_type: mime_type_for(resolved)
		body:         data
	}
}

// resolve_asset_path strictly canonicalizes `req_path` within `root_dir`,
// blocking null bytes, `..` traversal, percent-encoded traversal, and
// symlinks escaping `root_dir`.
pub fn (s Server) resolve_asset_path(req_path string) !string {
	if s.root_real == '' {
		return error('vulpi.plugins.localhost: no root_dir configured')
	}
	decoded := decode_path_layers(req_path)!
	if decoded.contains('\0') {
		return error('vulpi.plugins.localhost: traversal denied (null byte)')
	}
	norm := decoded.replace('\\', '/')
	mut segments := []string{}
	for seg in norm.split('/') {
		if seg == '' || seg == '.' {
			continue
		}
		if seg == '..' {
			return error('vulpi.plugins.localhost: traversal denied (.. segment)')
		}
		segments << seg
	}
	rel := if segments.len == 0 { s.config.index_file } else { segments.join('/') }
	candidate := os.join_path(s.root_real, rel)
	if os.is_dir(candidate) {
		index_candidate := os.join_path(candidate, s.config.index_file)
		return verify_within_root(s.root_real, index_candidate)
	}
	return verify_within_root(s.root_real, candidate)
}

// verify_within_root resolves `candidate` and verifies containment inside `root_real`.
fn verify_within_root(root_real string, candidate string) !string {
	if !os.exists(candidate) {
		return error('vulpi.plugins.localhost: asset not found')
	}
	real_target := os.real_path(candidate)
	norm_root := root_real.replace('\\', '/').trim_right('/')
	norm_target := real_target.replace('\\', '/')
	if norm_target != norm_root && !norm_target.starts_with(norm_root + '/') {
		return error('vulpi.plugins.localhost: symlink escapes root_dir')
	}
	if !os.is_file(real_target) {
		return error('vulpi.plugins.localhost: target is not a regular file')
	}
	return real_target
}

// mime_type_for returns a safe Content-Type header value for `path`.
pub fn mime_type_for(path string) string {
	ext := os.file_ext(path).to_lower()
	return match ext {
		'.html', '.htm' { 'text/html; charset=utf-8' }
		'.js', '.mjs' { 'application/javascript; charset=utf-8' }
		'.css' { 'text/css; charset=utf-8' }
		'.json' { 'application/json; charset=utf-8' }
		'.svg' { 'image/svg+xml' }
		'.png' { 'image/png' }
		'.jpg', '.jpeg' { 'image/jpeg' }
		'.webp' { 'image/webp' }
		'.ico' { 'image/x-icon' }
		'.wasm' { 'application/wasm' }
		'.txt' { 'text/plain; charset=utf-8' }
		else { 'application/octet-stream' }
	}
}

// parse_query_params parses a URL query string into decoded key/value pairs.
pub fn parse_query_params(raw_query string) map[string]string {
	mut out := map[string]string{}
	if raw_query.trim_space() == '' {
		return out
	}
	for pair in raw_query.split('&') {
		if pair == '' {
			continue
		}
		if eq := pair.index('=') {
			k := percent_decode(pair[..eq].replace('+', ' '))
			v := percent_decode(pair[eq + 1..].replace('+', ' '))
			out[k] = v
		} else {
			out[percent_decode(pair.replace('+', ' '))] = ''
		}
	}
	return out
}

fn text_response(code int, status string, msg string) HttpResponseData {
	return HttpResponseData{
		status_code:  code
		status_text:  status
		content_type: 'text/plain; charset=utf-8'
		body:         msg.bytes()
	}
}

fn split_target(target string) (string, string) {
	if q := target.index('?') {
		return target[..q], target[q + 1..]
	}
	return target, ''
}

fn decode_path_layers(input string) !string {
	mut cur := input
	for _ in 0 .. 4 {
		if cur.contains('\0') {
			return error('vulpi.plugins.localhost: traversal denied (null byte)')
		}
		norm := cur.replace('\\', '/')
		for seg in norm.split('/') {
			if seg == '..' {
				return error('vulpi.plugins.localhost: traversal denied (.. segment)')
			}
		}
		next := percent_decode(cur)
		if next == cur {
			break
		}
		cur = next
	}
	return cur
}

fn hex_val(ch u8) int {
	if ch >= `0` && ch <= `9` {
		return int(ch - `0`)
	}
	if ch >= `a` && ch <= `f` {
		return int(ch - `a`) + 10
	}
	if ch >= `A` && ch <= `F` {
		return int(ch - `A`) + 10
	}
	return -1
}

fn percent_decode(s string) string {
	if !s.contains('%') {
		return s
	}
	mut out := []u8{cap: s.len}
	mut i := 0
	for i < s.len {
		if s[i] == `%` && i + 2 < s.len {
			hi := hex_val(s[i + 1])
			lo := hex_val(s[i + 2])
			if hi >= 0 && lo >= 0 {
				out << u8((hi << 4) | lo)
				i += 3
				continue
			}
		}
		out << s[i]
		i++
	}
	return out.bytestr()
}
