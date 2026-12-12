// Module vulpi.plugins.http provides allowlisted HTTP GET access for
// Vulpi plugins. Naming: this directory is `vulpi/plugins/http/`, so
// following the sibling rule (`vulpi/plugins` is `vulpi.plugins`), the
// manifest name and import path are `vulpi.plugins.http`; the V module
// declaration is the last segment, `http`.
//
// Only GET is provided. A URL is fetched only when its scheme is
// `https` (plain `http` is allowed only for `localhost` and
// `127.0.0.1`), its host exactly matches an entry in the client
// allowlist (case-insensitive, no wildcards, port ignored), and it
// carries no credentials and no fragment. An empty allowlist denies
// every URL. The whole response body is read into memory and returned
// as a string, so there is no streaming; a body larger than the client
// size cap is an error, checked after the fetch returns.
//
// The default fetcher is a `net.http` GET with redirects disabled
// (`allow_redirect: false`), so a redirect can never carry a request
// to a host outside the allowlist: a 3xx response is returned to the
// caller like any other response instead of being followed. This
// module does not reject non-2xx status codes: the body of the
// response is returned as-is. Callers that need status control must
// inject their own `fetch` function.
module http

import net.http
import net.urllib

// default_max_bytes is the default response body size cap: 1 MiB.
pub const default_max_bytes = 1024 * 1024

// FetchFn fetches `url` and returns its response body. Tests inject a
// fake FetchFn so they never touch the network.
pub type FetchFn = fn (url string) !string

// default_fetch is the real fetcher: a GET through `net.http` with
// redirects disabled, so the allowlist cannot be bypassed by a
// redirect. It returns the response body; see the module comment for
// the status behaviour.
fn default_fetch(url string) !string {
	resp := http.fetch(
		url:            url
		allow_redirect: false
	)!
	return resp.body
}

// HttpClient is an allowlisted HTTP GET client. The zero value denies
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
	// fetch performs the GET. It defaults to a `net.http` GET; tests
	// replace it with a fake so they never touch the network.
	fetch FetchFn = default_fetch
}

// new_client returns an HttpClient that may fetch `allowed_hosts` with
// the default size cap and the real `net.http` fetcher.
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

// get fetches `url` and returns its response body as a string.
// It returns an error when the URL is empty or unparseable, its scheme
// is not `https` (or `http` for `localhost`/`127.0.0.1`), it carries
// credentials or a fragment, its host is not in the allowlist, the
// fetch fails, or the body exceeds the size cap.
pub fn (c HttpClient) get(url string) !string {
	trimmed := url.trim_space()
	if trimmed == '' {
		return error('vulpi.plugins.http: url must not be empty')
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
	body := c.fetch(trimmed)!
	limit := if c.max_bytes > 0 { c.max_bytes } else { default_max_bytes }
	if body.len > limit {
		return error('vulpi.plugins.http: response body of ${body.len} bytes exceeds max_bytes ${limit}')
	}
	return body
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
