// Per-frame origin extraction, bridge origin verification, navigation
// policy enforcement, and Content-Security-Policy helpers for vulpi.webview.
module webview

import net.urllib

// default_csp_header is the default Content-Security-Policy applied to
// `vulpi://app/` documents when no explicit `Config.csp` is set.
pub const default_csp_header = "default-src 'self' vulpi:; script-src 'self' 'unsafe-inline' vulpi:; style-src 'self' 'unsafe-inline' vulpi:; img-src 'self' data: blob: vulpi:; font-src 'self' data: vulpi:; connect-src 'self' vulpi:; object-src 'none'; base-uri 'self' vulpi:; frame-ancestors 'none'"

// extract_origin normalizes a full URL into its security origin string:
//   - `https://example.com:8443/app` -> `https://example.com:8443`
//   - `http://localhost:5173/` -> `http://localhost:5173`
//   - `vulpi://app/index.html` -> `vulpi://app`
//   - `file:///tmp/page.html` -> `file://`
//   - `about:blank` -> `about:blank`
// Dangerous or unparseable URLs (`javascript:`, `data:`, `vbscript:`,
// null bytes, embedded credentials) return `''` (fail closed).
pub fn extract_origin(raw_url string) string {
	trimmed := raw_url.trim_space()
	if trimmed == '' || trimmed.contains('\0') {
		return ''
	}
	lower := trimmed.to_lower()
	if lower.starts_with('javascript:') || lower.starts_with('data:')
		|| lower.starts_with('vbscript:') {
		return ''
	}
	if lower.starts_with('about:') {
		return 'about:blank'
	}
	if lower.starts_with('file://') {
		return 'file://'
	}
	parsed := urllib.parse(trimmed) or { return '' }
	if has_credentials_in_authority(trimmed) {
		return ''
	}
	scheme := parsed.scheme.to_lower()
	host := parsed.host.to_lower()
	if scheme == '' || host == '' {
		return ''
	}
	return '${scheme}://${host}'
}

// is_bridge_origin_allowed verifies that the real per-message `sender_origin`
// reported by the native webview matches the expected `attach_origin` or
// an explicit `allow_subframe_origins` opt-in. Empty `sender_origin` fails
// closed whenever `attach_origin` is non-empty.
pub fn is_bridge_origin_allowed(sender_origin string, attach_origin string, allow_subframe_origins []string) bool {
	sender := sender_origin.trim_space()
	expected := attach_origin.trim_space()
	if expected == '*' {
		return sender != ''
	}
	if sender == '' {
		return expected == ''
	}
	if expected != '' && sender == expected {
		return true
	}
	for opt in allow_subframe_origins {
		allowed := opt.trim_space()
		if allowed == '*' || (allowed != '' && sender == allowed) {
			return true
		}
	}
	return false
}

// check_navigation reports whether top-level navigation to `target_url`
// is allowed under `cfg`. Dangerous schemes (`javascript:`, `data:`,
// `vbscript:`), null bytes, and embedded credentials are always denied.
// `vulpi://` and `about:blank` are allowed; `file://` is allowed when
// `cfg.url` uses `file://` (same origin) or `navigation_allowlist` grants
// it; `http://`/`https://` is allowed only for `cfg.url`'s own origin
// or when `cfg.allow_remote_navigation` is true and the URL matches
// `cfg.navigation_allowlist`.
pub fn check_navigation(target_url string, cfg Config) bool {
	trimmed := target_url.trim_space()
	if trimmed == '' || trimmed.contains('\0') {
		return false
	}
	lower := trimmed.to_lower()
	if lower.starts_with('javascript:') || lower.starts_with('data:')
		|| lower.starts_with('vbscript:') {
		return false
	}
	if has_credentials_in_authority(trimmed) {
		return false
	}
	if lower == 'about:blank' {
		return true
	}
	parsed := urllib.parse(trimmed) or { return false }
	scheme := parsed.scheme.to_lower()
	if scheme == 'vulpi' {
		host := parsed.host.to_lower()
		return host == 'app' || host == 'localhost' || host == 'ipc-bin'
	}
	if scheme == 'file' {
		if cfg.url.to_lower().starts_with('file://') {
			return true
		}
		return matches_nav_allowlist(trimmed, cfg.navigation_allowlist)
	}
	if scheme == 'http' || scheme == 'https' {
		target_origin := extract_origin(trimmed)
		if target_origin == '' {
			return false
		}
		// Allow initial configured URL and same-origin navigation for dev servers.
		if cfg.url != '' {
			cfg_origin := extract_origin(cfg.url)
			if cfg_origin != '' && target_origin == cfg_origin {
				return true
			}
		}
		if !cfg.allow_remote_navigation {
			return false
		}
		host := strip_origin_port(parsed.host).to_lower()
		is_loopback := host == 'localhost' || host == '127.0.0.1'
		if scheme == 'http' && !cfg.allow_insecure_http && !is_loopback {
			return false
		}
		return matches_nav_allowlist(trimmed, cfg.navigation_allowlist)
			|| matches_nav_allowlist(target_origin, cfg.navigation_allowlist)
	}
	return false
}

// should_allow_popup reports whether a `target=_blank` / new-window request
// to `target_url` should be permitted. External popups are denied by default
// unless `cfg.allow_remote_navigation` is true and `target_url` explicitly
// matches `cfg.navigation_allowlist`.
pub fn should_allow_popup(target_url string, cfg Config) bool {
	trimmed := target_url.trim_space()
	if trimmed == '' || !cfg.allow_remote_navigation {
		return false
	}
	return matches_nav_allowlist(trimmed, cfg.navigation_allowlist)
}

// effective_csp returns `cfg.csp` if non-empty, otherwise `default_csp_header`.
pub fn effective_csp(cfg Config) string {
	if cfg.csp.trim_space() != '' {
		return cfg.csp.trim_space()
	}
	return default_csp_header
}

// has_credentials_in_authority reports whether `url` embeds `@` in its authority.
fn has_credentials_in_authority(url string) bool {
	idx := url.index('://') or { return false }
	rest := url[idx + 3..]
	mut end := rest.len
	for i, ch in rest {
		if ch == `/` || ch == `?` || ch == `#` {
			end = i
			break
		}
	}
	return rest[..end].contains('@')
}

// strip_origin_port removes `:port` from `host`, preserving IPv6 brackets.
fn strip_origin_port(host string) string {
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

// matches_nav_allowlist checks if `url` equals or shares a path/origin prefix
// with an entry in `allowlist`.
fn matches_nav_allowlist(url string, allowlist []string) bool {
	for entry in allowlist {
		t := entry.trim_space()
		if t == '' {
			continue
		}
		if url == t {
			return true
		}
		if t.ends_with('/') && url.starts_with(t) {
			return true
		}
		if url.starts_with('${t}/') || url.starts_with('${t}?') {
			return true
		}
	}
	return false
}
