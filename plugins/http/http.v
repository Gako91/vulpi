// Module vulpi.plugins.http provides allowlisted HTTP access for Vulpi
// plugins. Naming: this directory is `vulpi/plugins/http/`, so following
// the sibling rule (`vulpi/plugins` is `vulpi.plugins`), the manifest
// name and import path are `vulpi.plugins.http`; the V module
// declaration is the last segment, `http`.
//
// A URL is fetched only when its scheme is `https` (plain `http` is
// allowed only for `localhost` and `127.0.0.1`), its host exactly
// matches an entry in the client allowlist (case-insensitive, no
// wildcards, port ignored), and it carries no credentials, fragments,
// or control characters. Redirects are disabled (`allow_redirect: false`).
//
// `max_bytes` is enforced during streaming/chunked reading via
// `net.http.FetchConfig.on_progress_body` + `stop_copying_limit`,
// aborting oversized responses at the socket layer before buffering an
// unbounded body into RAM.
module http

import net.http as net_http
import net.urllib
import time

// default_max_bytes is the default response body size cap: 1 MiB.
pub const default_max_bytes = 1024 * 1024

// default_timeout_ms is the default request timeout: 30 seconds.
pub const default_timeout_ms = 30_000

// HttpMethod enumerates supported HTTP methods for `HttpClient.request`.
pub enum HttpMethod {
	// get issues an HTTP GET request.
	get
	// post issues an HTTP POST request.
	post
	// put issues an HTTP PUT request.
	put
	// delete issues an HTTP DELETE request.
	delete
	// patch issues an HTTP PATCH request.
	patch
	// head issues an HTTP HEAD request.
	head
}

// RequestOptions configures a single HTTP request passed to `HttpClient.request`.
pub struct RequestOptions {
pub:
	// method selects the HTTP verb (default `.get`).
	method HttpMethod = .get
	// url is the target URL, validated against the client allowlist.
	url string
	// headers holds optional custom request headers.
	headers map[string]string
	// body holds the optional request body (used by POST/PUT/PATCH/DELETE).
	body string
	// timeout_ms overrides the client timeout when positive.
	timeout_ms int
	// max_bytes overrides the client response body cap when positive.
	max_bytes int
}

// HttpResponse holds the status, headers, and body returned by `request`.
pub struct HttpResponse {
pub:
	// status_code is the HTTP response status code.
	status_code int
	// headers holds lowercased response header key/value pairs.
	headers map[string]string
	// body holds the response body bytes as a string.
	body string
}

// FetchFn fetches `url` and returns its response body. Tests inject a
// fake FetchFn so they never touch the network.
pub type FetchFn = fn (url string) !string

// RequestFn executes a validated `RequestOptions` bounded by `limit` bytes.
// Tests can inject a fake RequestFn to verify methods, headers, and timeouts.
pub type RequestFn = fn (opts RequestOptions, limit int) !HttpResponse

// default_fetch is the legacy single-URL GET helper retained for struct
// defaults; `get` routes through `default_request` (streaming cap)
// whenever `fetch` has not been overridden by a caller.
fn default_fetch(url string) !string {
	resp := default_request(RequestOptions{
		method:     .get
		url:        url
		timeout_ms: default_timeout_ms
		max_bytes:  default_max_bytes
	}, default_max_bytes)!
	return resp.body
}

// to_net_method maps `HttpMethod` to `net.http.Method`.
fn to_net_method(m HttpMethod) net_http.Method {
	return match m {
		.get { net_http.Method.get }
		.post { net_http.Method.post }
		.put { net_http.Method.put }
		.delete { net_http.Method.delete }
		.patch { net_http.Method.patch }
		.head { net_http.Method.head }
	}
}

// parse_method parses an HTTP method string (case-insensitive).
pub fn parse_method(name string) !HttpMethod {
	return match name.trim_space().to_upper() {
		'GET' { HttpMethod.get }
		'POST' { HttpMethod.post }
		'PUT' { HttpMethod.put }
		'DELETE' { HttpMethod.delete }
		'PATCH' { HttpMethod.patch }
		'HEAD' { HttpMethod.head }
		else { error('vulpi.plugins.http: unsupported HTTP method "${name}"') }
	}
}

// default_request executes `opts` through `net.http.fetch` with
// redirects disabled, timeouts applied, custom headers validated, and
// `limit` enforced mid-stream via `on_progress_body`.
fn default_request(opts RequestOptions, limit int) !HttpResponse {
	mut hdr := net_http.Header{}
	for k, v in opts.headers {
		hdr.add_custom(k, v) or {
			return error('vulpi.plugins.http: invalid header "${k}": ${err.msg()}')
		}
	}
	timeout_ms := if opts.timeout_ms > 0 { opts.timeout_ms } else { default_timeout_ms }
	timeout_dur := i64(timeout_ms) * time.millisecond
	resp := net_http.fetch(
		url:                opts.url
		method:             to_net_method(opts.method)
		header:             hdr
		data:               opts.body
		read_timeout:       timeout_dur
		write_timeout:      timeout_dur
		allow_redirect:     false
		max_retries:        0
		stop_copying_limit: i64(limit)
		on_progress_body:   fn [limit] (_req &net_http.Request, _chunk []u8, body_read_so_far u64, body_expected_size u64, _status int) ! {
			if body_expected_size > 0 && body_expected_size > u64(limit) {
				return error('vulpi.plugins.http: response body of ${body_expected_size} bytes exceeds max_bytes ${limit}')
			}
			if body_read_so_far > u64(limit) {
				return error('vulpi.plugins.http: response body of ${body_read_so_far} bytes exceeds max_bytes ${limit}')
			}
		}
	)!
	if resp.body.len > limit {
		return error('vulpi.plugins.http: response body of ${resp.body.len} bytes exceeds max_bytes ${limit}')
	}
	mut resp_headers := map[string]string{}
	for k in resp.header.keys() {
		resp_headers[k.to_lower()] = resp.header.custom_values(k).join(', ')
	}
	return HttpResponse{
		status_code: resp.status_code
		headers:     resp_headers
		body:        resp.body
	}
}

// HttpClient is an allowlisted HTTP client. The zero value denies
// every URL, because its allowlist is empty.
pub struct HttpClient {
pub:
	// allowed_hosts holds the exact host names that may be fetched,
	// matched case-insensitively with no wildcards. An empty list
	// denies every URL.
	allowed_hosts []string
	// max_bytes caps the response body size in bytes. A value at or
	// below zero uses `default_max_bytes`.
	max_bytes int = default_max_bytes
	// timeout_ms caps request read/write duration in milliseconds.
	// A value at or below zero uses `default_timeout_ms`.
	timeout_ms int = default_timeout_ms
	// fetch performs GET when overridden by tests.
	fetch FetchFn = default_fetch
	// request_fn performs general HTTP requests when overridden by tests.
	request_fn RequestFn = default_request
}

// new_client returns an HttpClient that may fetch `allowed_hosts` with
// the default size cap, default timeout, and the real `net.http` engine.
pub fn new_client(allowed_hosts []string) HttpClient {
	return HttpClient{
		allowed_hosts: allowed_hosts
	}
}

// allows_host reports whether `host` exactly matches an allowlist
// entry, case-insensitively and with no wildcards. The port, when
// present, is not part of the match.
pub fn (c HttpClient) allows_host(host string) bool {
	name := host_name(host).to_lower()
	if name == '' {
		return false
	}
	for allowed in c.allowed_hosts {
		if allowed.trim_space().to_lower() == name {
			return true
		}
	}
	return false
}

// validate_url checks `url` against scheme, credential, fragment,
// control-character, and host-allowlist rules, returning the trimmed URL.
pub fn (c HttpClient) validate_url(url string) !string {
	trimmed := url.trim_space()
	if trimmed == '' {
		return error('vulpi.plugins.http: url must not be empty')
	}
	for ch in trimmed {
		if ch < 0x20 || ch == 0x7f {
			return error('vulpi.plugins.http: url contains control character')
		}
	}
	if trimmed.contains('#') {
		return error('vulpi.plugins.http: url fragment denied: "${url}"')
	}
	parsed := urllib.parse(trimmed) or {
		return error('vulpi.plugins.http: invalid url "${url}": ${err.msg()}')
	}
	if has_credentials(trimmed) {
		return error('vulpi.plugins.http: url credentials denied: "${url}"')
	}
	host := host_name(parsed.host)
	if host == '' {
		return error('vulpi.plugins.http: url host must not be empty: "${url}"')
	}
	scheme := parsed.scheme.to_lower()
	is_local := host.to_lower() == 'localhost' || host == '127.0.0.1'
	if scheme == 'http' {
		if !is_local {
			return error('vulpi.plugins.http: plain http denied for non-localhost host "${host}"')
		}
	} else if scheme != 'https' {
		return error('vulpi.plugins.http: url scheme denied: "${parsed.scheme}"')
	}
	if !c.allows_host(parsed.host) {
		return error('vulpi.plugins.http: host not allowed: "${host}"')
	}
	return trimmed
}

// validate_headers checks every custom header name and value against
// CRLF/NUL injection and invalid token characters.
pub fn validate_headers(headers map[string]string) ! {
	for k, v in headers {
		if k.trim_space() == '' || k.trim_space() != k {
			return error('vulpi.plugins.http: invalid header name "${k}"')
		}
		for ch in k {
			is_alpha := (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`)
			is_digit := ch >= `0` && ch <= `9`
			if !is_alpha && !is_digit && ch != `-` && ch != `_` {
				return error('vulpi.plugins.http: invalid header name character in "${k}"')
			}
		}
		for ch in v {
			if ch == `\r` || ch == `\n` || ch == 0 {
				return error('vulpi.plugins.http: header value contains forbidden control character for "${k}"')
			}
		}
	}
}

// effective_limit resolves the active body size cap in bytes.
fn (c HttpClient) effective_limit(override int) int {
	if override > 0 {
		return override
	}
	if c.max_bytes > 0 {
		return c.max_bytes
	}
	return default_max_bytes
}

// effective_timeout resolves the active request timeout in milliseconds.
fn (c HttpClient) effective_timeout(override int) int {
	if override > 0 {
		return override
	}
	if c.timeout_ms > 0 {
		return c.timeout_ms
	}
	return default_timeout_ms
}

// get fetches `url` and returns its response body as a string, enforcing
// `max_bytes` during streaming/chunked reading when using the default
// transport.
pub fn (c HttpClient) get(url string) !string {
	trimmed := c.validate_url(url)!
	limit := c.effective_limit(0)
	if voidptr(c.fetch) != voidptr(default_fetch) {
		body := c.fetch(trimmed)!
		if body.len > limit {
			return error('vulpi.plugins.http: response body of ${body.len} bytes exceeds max_bytes ${limit}')
		}
		return body
	}
	resp := c.request(RequestOptions{
		method:     .get
		url:        trimmed
		timeout_ms: c.effective_timeout(0)
		max_bytes:  limit
	})!
	return resp.body
}

// request executes an allowlisted HTTP request supporting GET, POST, PUT,
// DELETE, PATCH, and HEAD with custom headers, timeouts, and streaming
// body size enforcement.
pub fn (c HttpClient) request(opts RequestOptions) !HttpResponse {
	trimmed := c.validate_url(opts.url)!
	validate_headers(opts.headers)!
	limit := c.effective_limit(opts.max_bytes)
	timeout_ms := c.effective_timeout(opts.timeout_ms)
	resolved := RequestOptions{
		method:     opts.method
		url:        trimmed
		headers:    opts.headers.clone()
		body:       opts.body
		timeout_ms: timeout_ms
		max_bytes:  limit
	}
	resp := c.request_fn(resolved, limit)!
	if resp.body.len > limit {
		return error('vulpi.plugins.http: response body of ${resp.body.len} bytes exceeds max_bytes ${limit}')
	}
	return resp
}

// has_credentials reports whether `url` carries userinfo: an `@` in
// the authority segment between `://` and the next `/` or `?`.
fn has_credentials(url string) bool {
	scheme_end := url.index('://') or { return false }
	rest := url[scheme_end + 3..]
	mut end := rest.len
	for i, ch in rest {
		if ch == `/` || ch == `?` {
			end = i
			break
		}
	}
	return rest[..end].contains('@')
}

// host_name returns `host` without a port. Bracketed IPv6 hosts keep
// their brackets, so they never compare equal to a plain host name.
fn host_name(host string) string {
	trimmed := host.trim_space()
	if trimmed.starts_with('[') {
		if end := trimmed.index(']') {
			return trimmed[..end + 1]
		}
		return trimmed
	}
	if colon := trimmed.last_index(':') {
		return trimmed[..colon]
	}
	return trimmed
}
