// HTTPS streaming artifact downloader with progress callbacks, timeout,
// max-bytes enforcement, and incremental SHA-256 verification for vulpi.updater.
module updater

import crypto.sha256
import encoding.hex
import net.ssl
import net.urllib
import os
import strconv
import time

// default_max_download_bytes caps streamed update artifacts at 256 MiB.
pub const default_max_download_bytes = i64(256 * 1024 * 1024)

// default_download_timeout_ms sets the default read timeout (30 seconds).
pub const default_download_timeout_ms = 30_000

const max_https_redirects = 5
const stream_buf_bytes = 64 * 1024

// ProgressCallback receives `(bytes_downloaded, total_bytes_or_zero)` while
// streaming an update artifact.
pub type ProgressCallback = fn (downloaded i64, total i64)

// ChunkReceiver consumes streamed response chunks during download.
pub type ChunkReceiver = fn (chunk []u8, total i64, status_code int) !

// StreamTransport abstracts HTTPS streaming transport so tests can exercise
// streaming limits, progress, timeouts, and SHA-256 failures deterministically.
pub interface StreamTransport {
	// stream_get performs an HTTPS GET for `url` with `timeout_ms` and delivers
	// body chunks to `on_chunk`. Returns the HTTP status code.
	stream_get(url string, timeout_ms int, on_chunk ChunkReceiver) !int
}

// NetHttpTransport is the production `StreamTransport` backed by `net.ssl`
// streaming HTTP/1.1 over TLS with certificate validation enabled.
pub struct NetHttpTransport {}

// stream_get performs an HTTPS GET via `net.ssl` with certificate validation
// enabled and streams response body chunks directly to `on_chunk`.
pub fn (t NetHttpTransport) stream_get(url string, timeout_ms int, on_chunk ChunkReceiver) !int {
	mut current_url := url
	timeout := if timeout_ms > 0 {
		i64(timeout_ms) * time.millisecond
	} else {
		i64(default_download_timeout_ms) * time.millisecond
	}
	for _ in 0 .. max_https_redirects + 1 {
		if !current_url.starts_with('https://') || current_url.len == 'https://'.len {
			return error('updater.download: url "${current_url}" must use https')
		}
		parsed := urllib.parse(current_url) or {
			return error('updater.download: invalid url "${current_url}"')
		}
		host_only, port := split_https_host_port(parsed.host)!
		req_path := build_request_path(parsed)

		mut conn := ssl.new_ssl_conn(
			validate:      true
			read_timeout:  timeout
			write_timeout: timeout
		)!
		conn.dial(host_only, port) or {
			conn.shutdown() or {}
			return error('updater.download: TLS connect failed for ${host_only}:${port}: ${err.msg()}')
		}
		req := 'GET ${req_path} HTTP/1.1\r\nHost: ${parsed.host}\r\nUser-Agent: vulpi-updater/1.0\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n'
		conn.write_string(req) or {
			conn.shutdown() or {}
			return error('updater.download: failed sending HTTPS request: ${err.msg()}')
		}

		status_code, headers, initial_body := read_https_headers(mut conn) or {
			conn.shutdown() or {}
			return err
		}
		if status_code in [301, 302, 303, 307, 308] {
			conn.shutdown() or {}
			loc := headers['location'] or {
				return error('updater.download: redirect ${status_code} missing Location header')
			}
			current_url = resolve_redirect_https_url(parsed, loc)!
			continue
		}
		if status_code >= 400 {
			conn.shutdown() or {}
			return error('updater.download: server returned HTTP ${status_code}')
		}
		is_chunked := (headers['transfer-encoding'] or { '' }).to_lower().contains('chunked')
		expected_total := (headers['content-length'] or { '0' }).i64()

		stream_https_body(mut conn, initial_body, is_chunked, expected_total, status_code,
			on_chunk) or {
			conn.shutdown() or {}
			return err
		}
		conn.shutdown() or {}
		return status_code
	}
	return error('updater.download: exceeded maximum HTTPS redirects (${max_https_redirects})')
}

// split_https_host_port parses `host[:port]` and defaults HTTPS port to 443.
fn split_https_host_port(authority string) !(string, int) {
	if authority.trim_space() == '' {
		return error('updater.download: missing URL host')
	}
	if authority.starts_with('[') {
		end := authority.index(']') or { return error('updater.download: invalid IPv6 host') }
		host := authority[1..end]
		rest := authority[end + 1..]
		if rest.starts_with(':') {
			p := rest[1..].int()
			if p <= 0 || p > 65535 {
				return error('updater.download: invalid port in "${authority}"')
			}
			return host, p
		}
		return host, 443
	}
	if colon := authority.last_index(':') {
		p := authority[colon + 1..].int()
		if p <= 0 || p > 65535 {
			return error('updater.download: invalid port in "${authority}"')
		}
		return authority[..colon], p
	}
	return authority, 443
}

fn build_request_path(parsed urllib.URL) string {
	mut p := if parsed.path == '' { '/' } else { parsed.path }
	if parsed.raw_query != '' {
		p += '?${parsed.raw_query}'
	}
	return p
}

fn resolve_redirect_https_url(base urllib.URL, location string) !string {
	loc := location.trim_space()
	if loc.starts_with('https://') {
		return loc
	}
	if loc.starts_with('http://') {
		return error('updater.download: insecure redirect to http:// denied')
	}
	if loc.starts_with('/') {
		return 'https://${base.host}${loc}'
	}
	return error('updater.download: unsupported redirect Location "${loc}"')
}

// read_https_headers reads until `\r\n\r\n` and returns `(status_code, lower_headers, body_tail)`.
fn read_https_headers(mut conn ssl.SSLConn) !(int, map[string]string, []u8) {
	mut raw := []u8{}
	mut buf := []u8{len: 4096}
	mut header_end := -1
	for raw.len < 65536 {
		n := conn.read(mut buf) or {
			if err.code() == 0 && raw.len > 0 {
				break
			}
			return error('updater.download: failed reading HTTPS headers: ${err.msg()}')
		}
		if n <= 0 {
			break
		}
		raw << buf[..n]
		if idx := find_header_end(raw) {
			header_end = idx
			break
		}
	}
	if header_end < 0 {
		return error('updater.download: malformed or oversized HTTP response headers')
	}
	header_text := raw[..header_end].bytestr()
	tail := raw[header_end + 4..].clone()
	status_code, headers := parse_http_response_headers(header_text)!
	return status_code, headers, tail
}

fn find_header_end(buf []u8) ?int {
	if buf.len < 4 {
		return none
	}
	for i := 0; i <= buf.len - 4; i++ {
		if buf[i] == `\r` && buf[i + 1] == `\n` && buf[i + 2] == `\r` && buf[i + 3] == `\n` {
			return i
		}
	}
	return none
}

// parse_http_response_headers parses an HTTP/1.1 status line and headers into
// lowercase header keys.
pub fn parse_http_response_headers(header_text string) !(int, map[string]string) {
	lines := header_text.split('\r\n')
	if lines.len == 0 {
		return error('updater.download: empty HTTP response')
	}
	status_parts := lines[0].split_any(' \t')
	if status_parts.len < 2 || !status_parts[0].starts_with('HTTP/') {
		return error('updater.download: invalid HTTP status line "${lines[0]}"')
	}
	status_code := status_parts[1].int()
	if status_code < 100 || status_code > 599 {
		return error('updater.download: invalid HTTP status code ${status_code}')
	}
	mut headers := map[string]string{}
	for line in lines[1..] {
		if colon := line.index(':') {
			k := line[..colon].trim_space().to_lower()
			v := line[colon + 1..].trim_space()
			if k != '' {
				headers[k] = v
			}
		}
	}
	return status_code, headers
}

fn stream_https_body(mut conn ssl.SSLConn, initial_body []u8, is_chunked bool, expected_total i64, status_code int, on_chunk ChunkReceiver) ! {
	if is_chunked {
		mut pending := initial_body.clone()
		mut buf := []u8{len: stream_buf_bytes}
		for {
			for {
				crlf := find_crlf(pending) or { break }
				size_line := pending[..crlf].bytestr().all_before(';').trim_space()
				chunk_size := int(strconv.parse_int(size_line, 16, 64) or {
					return error('updater.download: invalid chunked size "${size_line}"')
				})
				if chunk_size == 0 {
					return
				}
				needed := crlf + 2 + chunk_size + 2
				if pending.len < needed {
					break
				}
				on_chunk(pending[crlf + 2..crlf + 2 + chunk_size], expected_total, status_code)!
				pending = pending[needed..].clone()
			}
			n := conn.read(mut buf) or {
				return error('updater.download: chunked read failed: ${err.msg()}')
			}
			if n <= 0 {
				return error('updater.download: unexpected EOF in chunked stream')
			}
			pending << buf[..n]
		}
		return
	}

	mut received := i64(0)
	if initial_body.len > 0 {
		on_chunk(initial_body, expected_total, status_code)!
		received += i64(initial_body.len)
	}
	if expected_total > 0 && received >= expected_total {
		return
	}
	mut buf := []u8{len: stream_buf_bytes}
	for {
		n := conn.read(mut buf) or {
			// EOF from closed server socket when Content-Length was omitted
			if expected_total == 0 && received > 0 {
				break
			}
			return error('updater.download: stream read failed: ${err.msg()}')
		}
		if n <= 0 {
			break
		}
		on_chunk(buf[..n], expected_total, status_code)!
		received += i64(n)
		if expected_total > 0 && received >= expected_total {
			break
		}
	}
}

fn find_crlf(buf []u8) ?int {
	if buf.len < 2 {
		return none
	}
	for i := 0; i <= buf.len - 2; i++ {
		if buf[i] == `\r` && buf[i + 1] == `\n` {
			return i
		}
	}
	return none
}

// DownloadConfig configures `download_verified` / `download_with_transport`.
pub struct DownloadConfig {
pub:
	// url is the HTTPS download URL.
	url string
	// expected_sha256 is the required lowercase/uppercase hex SHA-256 digest.
	expected_sha256 string
	// dest_path is the final destination file path for the verified artifact.
	dest_path string
	// timeout_ms bounds socket read/write waits in milliseconds.
	timeout_ms int = default_download_timeout_ms
	// max_bytes caps the total downloaded bytes (default 256 MiB).
	max_bytes i64 = default_max_download_bytes
	// on_progress is invoked as chunks are written.
	on_progress ?ProgressCallback
}

// DownloadResult summarizes a completed, SHA-256-verified artifact download.
pub struct DownloadResult {
pub:
	// path is the verified artifact path on disk (`dest_path`).
	path string
	// bytes_written is the exact byte count written.
	bytes_written i64
	// sha256 is the verified lowercase hex SHA-256 digest.
	sha256 string
	// status_code is the HTTP status code returned by the transport.
	status_code int
}

// download_verified streams `cfg.url` over HTTPS into `cfg.dest_path`,
// enforcing `cfg.timeout_ms`, `cfg.max_bytes`, and `cfg.expected_sha256`
// before atomically promoting the staged `.part` file.
pub fn download_verified(cfg DownloadConfig) !DownloadResult {
	return download_with_transport(cfg, NetHttpTransport{})
}

// download_with_transport executes `cfg` against `transport`, streaming
// chunks incrementally to `<dest_path>.part` and verifying SHA-256 before
// atomic rename. Any error cleans up the partial file.
pub fn download_with_transport(cfg DownloadConfig, transport StreamTransport) !DownloadResult {
	if !cfg.url.starts_with('https://') || cfg.url.len == 'https://'.len {
		return error('updater.download: url "${cfg.url}" must use https')
	}
	want_hash := cfg.expected_sha256.trim_space().to_lower()
	if !is_valid_sha256_hex(want_hash) {
		return error('updater.download: expected_sha256 must be a 64-char hex digest')
	}
	if cfg.dest_path.trim_space() == '' {
		return error('updater.download: dest_path must not be empty')
	}
	if cfg.max_bytes <= 0 {
		return error('updater.download: max_bytes must be positive')
	}
	dest_dir := os.dir(cfg.dest_path)
	if dest_dir != '' {
		os.mkdir_all(dest_dir)!
	}
	part_path := '${cfg.dest_path}.part'
	if os.exists(part_path) {
		os.rm(part_path)!
	}
	mut file := os.create(part_path)!
	mut hasher := sha256.new()
	mut written := i64(0)
	mut chunk_err := ''
	written_ref := &written
	err_ref := &chunk_err
	file_ref := &file
	max_bytes := cfg.max_bytes
	cb := cfg.on_progress

	status_code := transport.stream_get(cfg.url, cfg.timeout_ms, fn [mut hasher, written_ref, err_ref, file_ref, max_bytes, cb] (chunk []u8, total i64, _status int) ! {
		if chunk.len == 0 {
			return
		}
		unsafe {
			if *written_ref + i64(chunk.len) > max_bytes {
				*err_ref = 'updater.download: artifact exceeds max_bytes limit (${max_bytes})'
				return error(*err_ref)
			}
			file_ref.write(chunk) or {
				*err_ref = 'updater.download: failed writing chunk: ${err.msg()}'
				return error(*err_ref)
			}
			hasher.write(chunk) or {
				*err_ref = 'updater.download: failed hashing chunk: ${err.msg()}'
				return error(*err_ref)
			}
			*written_ref += i64(chunk.len)
			if progress_fn := cb {
				progress_fn(*written_ref, total)
			}
		}
	}) or {
		file.close()
		os.rm(part_path) or {}
		if chunk_err != '' {
			return error(chunk_err)
		}
		return err
	}
	file.close()

	if status_code < 200 || status_code >= 300 {
		os.rm(part_path) or {}
		return error('updater.download: unexpected HTTP status ${status_code}')
	}

	actual_hash := hex.encode(hasher.sum([]u8{}))
	if actual_hash != want_hash {
		os.rm(part_path) or {}
		return error('updater.download: sha256 mismatch (got ${actual_hash}, want ${want_hash})')
	}

	if os.exists(cfg.dest_path) {
		os.rm(cfg.dest_path)!
	}
	os.mv(part_path, cfg.dest_path)!
	return DownloadResult{
		path:          cfg.dest_path
		bytes_written: written
		sha256:        actual_hash
		status_code:   status_code
	}
}

// is_valid_sha256_hex reports whether `s` is a 64-character hex string.
fn is_valid_sha256_hex(s string) bool {
	if s.len != 64 {
		return false
	}
	for ch in s {
		is_digit := ch >= `0` && ch <= `9`
		is_lower := ch >= `a` && ch <= `f`
		is_upper := ch >= `A` && ch <= `F`
		if !is_digit && !is_lower && !is_upper {
			return false
		}
	}
	return true
}
