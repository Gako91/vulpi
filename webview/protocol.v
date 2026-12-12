// Custom `vulpi://` URI scheme handler (`vulpi://app/` static/embedded
// assets and `vulpi://ipc-bin/` zero-port binary IPC transfers) with
// strict path canonicalization (`../` rejection), MIME type mapping,
// SPA fallback, and Content-Security-Policy response headers.
module webview

import net.urllib
import sync
import vulpi.capabilities
import vulpi.ipc

// AssetEntry holds one registered static or embedded web asset.
pub struct AssetEntry {
pub:
	// data holds the raw asset bytes.
	data []u8
	// mime_type is the HTTP Content-Type (e.g. `text/html; charset=utf-8`).
	mime_type string
}

// ProtocolResponse represents a resolved `vulpi://` custom URI response.
pub struct ProtocolResponse {
pub:
	// status is the HTTP status code (200, 400, 404).
	status int
	// reason is the HTTP reason phrase.
	reason string
	// mime_type is the response Content-Type.
	mime_type string
	// body holds the response payload bytes.
	body []u8
	// headers holds security and cache response headers (including CSP).
	headers map[string]string
}

// ProtocolRegistry stores registered static/embedded `vulpi://app/` assets
// and an optional `ipc.BinaryStore` for `vulpi://ipc-bin/<id>`.
@[heap]
pub struct ProtocolRegistry {
mut:
	mu           &sync.RwMutex = sync.new_rwmutex()
	assets       map[string]AssetEntry
	spa_fallback bool = true
	csp          string
	binary_store &ipc.BinaryStore = unsafe { nil }
}

// g_default_protocol_registry is the shared registry used by native
// custom URI scheme handlers (`webkit_web_context_register_uri_scheme`,
// `WKURLSchemeHandler`, and `WebResourceRequested`).
const g_default_protocol_registry = new_protocol_registry()

// default_protocol_registry returns the process-wide `ProtocolRegistry`.
pub fn default_protocol_registry() &ProtocolRegistry {
	return g_default_protocol_registry
}

// new_protocol_registry allocates a fresh, thread-safe `ProtocolRegistry`.
pub fn new_protocol_registry() &ProtocolRegistry {
	return &ProtocolRegistry{
		mu:           sync.new_rwmutex()
		spa_fallback: true
		csp:          default_csp_header
	}
}

// set_csp sets the Content-Security-Policy header emitted on `vulpi://app/`
// responses. Passing an empty string restores `default_csp_header`.
pub fn (mut r ProtocolRegistry) set_csp(csp string) {
	r.mu.lock()
	defer { r.mu.unlock() }
	r.csp = if csp.trim_space() != '' { csp.trim_space() } else { default_csp_header }
}

// set_spa_fallback enables or disables `/index.html` fallback for extensionless paths.
pub fn (mut r ProtocolRegistry) set_spa_fallback(enabled bool) {
	r.mu.lock()
	defer { r.mu.unlock() }
	r.spa_fallback = enabled
}

// attach_binary_store binds `store` to serve `vulpi://ipc-bin/<id>` requests.
pub fn (mut r ProtocolRegistry) attach_binary_store(store &ipc.BinaryStore) {
	r.mu.lock()
	defer { r.mu.unlock() }
	r.binary_store = unsafe { store }
}

// register_asset registers binary bytes under `path` for `vulpi://app/<path>`.
// Traversal segments (`..`, `%2e%2e`, null bytes) are rejected.
pub fn (mut r ProtocolRegistry) register_asset(path string, data []u8, mime_type string) ! {
	cleaned := clean_protocol_path(path)!
	resolved_path := if cleaned == '' { 'index.html' } else { cleaned }
	resolved_mime := if mime_type.trim_space() != '' {
		mime_type.trim_space()
	} else {
		mime_type_for_path(resolved_path)
	}
	r.mu.lock()
	defer { r.mu.unlock() }
	r.assets[resolved_path] = AssetEntry{
		data:      data.clone()
		mime_type: resolved_mime
	}
}

// register_text_asset registers UTF-8 text under `path` for `vulpi://app/<path>`.
pub fn (mut r ProtocolRegistry) register_text_asset(path string, text string, mime_type string) ! {
	r.register_asset(path, text.bytes(), mime_type)!
}

// register_assets_map registers a map of relative path -> bytes with
// automatic MIME type inference.
pub fn (mut r ProtocolRegistry) register_assets_map(assets map[string][]u8) ! {
	for path, data in assets {
		r.register_asset(path, data, '')!
	}
}

// clear removes all registered assets and resets defaults (tests/reload).
pub fn (mut r ProtocolRegistry) clear() {
	r.mu.lock()
	defer { r.mu.unlock() }
	r.assets.clear()
	r.spa_fallback = true
	r.csp = default_csp_header
	r.binary_store = unsafe { nil }
}

// resolve_uri resolves a `vulpi://app/...` or `vulpi://ipc-bin/<id>` URI
// into a `ProtocolResponse` with MIME type and security headers. Rejects
// non-`vulpi://` schemes and any `../` or encoded traversal attempt.
pub fn (mut r ProtocolRegistry) resolve_uri(raw_uri string) !ProtocolResponse {
	trimmed := raw_uri.trim_space()
	if trimmed == '' || trimmed.contains('\0') {
		return error('webview.protocol: empty or null URI')
	}
	parsed := urllib.parse(trimmed) or {
		return error('webview.protocol: invalid URI "${raw_uri}"')
	}
	if parsed.scheme.to_lower() != 'vulpi' {
		return error('webview.protocol: unsupported scheme "${parsed.scheme}"')
	}
	host := parsed.host.to_lower()
	cleaned := clean_protocol_path(parsed.path)!
	if host == 'ipc-bin' {
		return r.resolve_ipc_bin(cleaned)
	}
	if host != 'app' && host != 'localhost' {
		return ProtocolResponse{
			status:    404
			reason:    'Not Found'
			mime_type: 'text/plain; charset=utf-8'
			body:      'Unknown vulpi host'.bytes()
			headers:   {
				'X-Content-Type-Options': 'nosniff'
			}
		}
	}
	req_path := if cleaned == '' { 'index.html' } else { cleaned }
	r.mu.rlock()
	csp := r.csp
	spa := r.spa_fallback
	mut entry := r.assets[req_path] or { AssetEntry{} }
	mut found := req_path in r.assets
	if !found && spa && !has_file_extension(req_path) {
		if fallback := r.assets['index.html'] {
			entry = fallback
			found = true
		}
	}
	r.mu.runlock()
	if !found {
		return ProtocolResponse{
			status:    404
			reason:    'Not Found'
			mime_type: 'text/plain; charset=utf-8'
			body:      'Asset not found: ${req_path}'.bytes()
			headers:   {
				'X-Content-Type-Options':  'nosniff'
				'Content-Security-Policy': csp
			}
		}
	}
	return ProtocolResponse{
		status:    200
		reason:    'OK'
		mime_type: entry.mime_type
		body:      entry.data.clone()
		headers:   {
			'Content-Type':            entry.mime_type
			'Content-Security-Policy': csp
			'X-Content-Type-Options':  'nosniff'
			'Cache-Control':           'no-cache'
		}
	}
}

// resolve_ipc_bin serves a binary payload from the attached `ipc.BinaryStore`.
fn (mut r ProtocolRegistry) resolve_ipc_bin(id string) !ProtocolResponse {
	if id == '' || id.contains('/') {
		return error('webview.protocol: invalid ipc-bin id "${id}"')
	}
	r.mu.rlock()
	mut store := r.binary_store
	r.mu.runlock()
	if store == unsafe { nil } {
		return ProtocolResponse{
			status:    404
			reason:    'Not Found'
			mime_type: 'text/plain; charset=utf-8'
			body:      'BinaryStore not attached'.bytes()
			headers:   {
				'X-Content-Type-Options': 'nosniff'
			}
		}
	}
	payload := store.get(id) or {
		return ProtocolResponse{
			status:    404
			reason:    'Not Found'
			mime_type: 'text/plain; charset=utf-8'
			body:      'Binary payload not found'.bytes()
			headers:   {
				'X-Content-Type-Options': 'nosniff'
			}
		}
	}
	return ProtocolResponse{
		status:    200
		reason:    'OK'
		mime_type: payload.mime_type
		body:      payload.data.clone()
		headers:   {
			'Content-Type':           payload.mime_type
			'X-Content-Type-Options': 'nosniff'
			'Cache-Control':          'no-store'
		}
	}
}

// register_protocol_asset registers an asset on the default global registry.
pub fn register_protocol_asset(path string, data []u8, mime_type string) ! {
	mut reg := default_protocol_registry()
	reg.register_asset(path, data, mime_type)!
}

// register_protocol_text_asset registers a text asset on the default global registry.
pub fn register_protocol_text_asset(path string, text string, mime_type string) ! {
	mut reg := default_protocol_registry()
	reg.register_text_asset(path, text, mime_type)!
}

// attach_protocol_binary_store binds `store` on the default global registry.
pub fn attach_protocol_binary_store(store &ipc.BinaryStore) {
	mut reg := default_protocol_registry()
	reg.attach_binary_store(store)
}

// resolve_protocol_uri resolves `raw_uri` against the default global registry.
pub fn resolve_protocol_uri(raw_uri string) !ProtocolResponse {
	mut reg := default_protocol_registry()
	return reg.resolve_uri(raw_uri)
}

// clean_protocol_path canonicalizes a `vulpi://` asset path and rejects
// `..`, encoded `%2e%2e`, backslashes, and null bytes.
pub fn clean_protocol_path(path string) !string {
	if path.contains('\\') || path.contains('\0') {
		return error('webview.protocol: unsafe character in path "${path}"')
	}
	return capabilities.clean_path(path)
}

// has_file_extension reports whether the final path segment contains `.`.
fn has_file_extension(path string) bool {
	last := path.all_after_last('/')
	return last.contains('.') && !last.starts_with('.')
}

// mime_type_for_path infers a safe Content-Type header from `path`'s extension.
pub fn mime_type_for_path(path string) string {
	lower := path.to_lower()
	if lower.ends_with('.html') || lower.ends_with('.htm') {
		return 'text/html; charset=utf-8'
	}
	if lower.ends_with('.js') || lower.ends_with('.mjs') {
		return 'application/javascript; charset=utf-8'
	}
	if lower.ends_with('.css') {
		return 'text/css; charset=utf-8'
	}
	if lower.ends_with('.json') || lower.ends_with('.map') {
		return 'application/json; charset=utf-8'
	}
	if lower.ends_with('.svg') {
		return 'image/svg+xml'
	}
	if lower.ends_with('.png') {
		return 'image/png'
	}
	if lower.ends_with('.jpg') || lower.ends_with('.jpeg') {
		return 'image/jpeg'
	}
	if lower.ends_with('.gif') {
		return 'image/gif'
	}
	if lower.ends_with('.webp') {
		return 'image/webp'
	}
	if lower.ends_with('.ico') {
		return 'image/x-icon'
	}
	if lower.ends_with('.woff2') {
		return 'font/woff2'
	}
	if lower.ends_with('.woff') {
		return 'font/woff'
	}
	if lower.ends_with('.ttf') {
		return 'font/ttf'
	}
	if lower.ends_with('.wasm') {
		return 'application/wasm'
	}
	if lower.ends_with('.txt') {
		return 'text/plain; charset=utf-8'
	}
	if lower.ends_with('.xml') {
		return 'application/xml; charset=utf-8'
	}
	return 'application/octet-stream'
}
