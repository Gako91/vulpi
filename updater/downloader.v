// HTTPS streaming artifact downloader with progress callbacks, timeout,
// max-bytes enforcement, and incremental SHA-256 verification for vulpi.updater.
module updater

import crypto.sha256
import encoding.hex
import net.http as nethttp
import os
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

// NetHttpTransport is the production `StreamTransport` backed by `net.http.fetch`
// with TLS certificate validation, HTTP/2 opt-in, HTTPS-only redirect guards,
// and bounded streaming (`stop_copying_limit: 1`).
pub struct NetHttpTransport {}

// stream_get performs an HTTPS GET via `net.http.fetch` with certificate
// validation enabled and streams response body chunks directly to `on_chunk`.
pub fn (t NetHttpTransport) stream_get(url string, timeout_ms int, on_chunk ChunkReceiver) !int {
	if !url.starts_with('https://') || url.len == 'https://'.len {
		return error('updater.download: url "${url}" must use https')
	}
	timeout := if timeout_ms > 0 {
		i64(timeout_ms) * time.millisecond
	} else {
		i64(default_download_timeout_ms) * time.millisecond
	}
	resp := nethttp.fetch(
		url:                          url
		method:                       .get
		user_agent:                   'vulpi-updater/1.0'
		validate:                     true
		allow_redirect:               true
		max_retries:                  0
		enable_http2:                 true
		read_timeout:                 timeout
		write_timeout:                timeout
		stop_copying_limit:           1
		max_total_decompressed_bytes: 0
		on_redirect:                  fn (_req &nethttp.Request, nredirects int, new_url string) ! {
			if nredirects > max_https_redirects {
				return error('updater.download: exceeded maximum HTTPS redirects (${max_https_redirects})')
			}
			if !new_url.starts_with('https://') || new_url.len == 'https://'.len {
				return error('updater.download: insecure redirect to "${new_url}" denied')
			}
		}
		on_progress_body:             fn [on_chunk] (_req &nethttp.Request, chunk []u8, _body_read_so_far u64, body_expected_size u64, status_code int) ! {
			if status_code >= 300 && status_code < 400 {
				return
			}
			if status_code >= 400 {
				return error('updater.download: server returned HTTP ${status_code}')
			}
			on_chunk(chunk, i64(body_expected_size), status_code)!
		}
	)!
	if resp.status_code >= 400 {
		return error('updater.download: server returned HTTP ${resp.status_code}')
	}
	return resp.status_code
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

@[heap]
struct DownloadState {
mut:
	file      os.File
	hasher    &sha256.Digest = sha256.new()
	written   i64
	chunk_err string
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
	mut st := &DownloadState{
		file: os.create(part_path)!
	}
	max_bytes := cfg.max_bytes
	cb := cfg.on_progress

	status_code := transport.stream_get(cfg.url, cfg.timeout_ms, fn [mut st, max_bytes, cb] (chunk []u8, total i64, _status int) ! {
		if chunk.len == 0 {
			return
		}
		if st.written + i64(chunk.len) > max_bytes {
			st.chunk_err = 'updater.download: artifact exceeds max_bytes limit (${max_bytes})'
			return error(st.chunk_err)
		}
		st.file.write(chunk) or {
			st.chunk_err = 'updater.download: failed writing chunk: ${err.msg()}'
			return error(st.chunk_err)
		}
		st.hasher.write(chunk) or {
			st.chunk_err = 'updater.download: failed hashing chunk: ${err.msg()}'
			return error(st.chunk_err)
		}
		st.written += i64(chunk.len)
		if progress_fn := cb {
			progress_fn(st.written, total)
		}
	}) or {
		st.file.close()
		os.rm(part_path) or {}
		if st.chunk_err != '' {
			return error(st.chunk_err)
		}
		return err
	}
	st.file.close()

	if status_code < 200 || status_code >= 300 {
		os.rm(part_path) or {}
		return error('updater.download: unexpected HTTP status ${status_code}')
	}

	actual_hash := hex.encode(st.hasher.sum([]u8{}))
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
		bytes_written: st.written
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
