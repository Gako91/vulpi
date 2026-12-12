module capabilities

// CapPrng holds deterministic xorshift64 state for capability fuzzing.
struct CapPrng {
mut:
	state u64
}

// next advances the state and returns the next 64-bit word.
fn (mut p CapPrng) next() u64 {
	p.state ^= p.state << 13
	p.state ^= p.state >> 7
	p.state ^= p.state << 17
	return p.state
}

// bytes returns a pseudo-random byte array of up to `max_len` bytes.
fn (mut p CapPrng) bytes(max_len int) []u8 {
	n := int(p.next() % u64(max_len + 1))
	mut out := []u8{len: n}
	for i in 0 .. n {
		out[i] = u8(p.next() & 0xff)
	}
	return out
}

// test_fuzz_clean_path_and_traversal exercises clean_path and
// is_path_allowed against adversarial encodings and random strings.
fn test_fuzz_clean_path_and_traversal() {
	adversarial := [
		'..',
		'../',
		'..\\',
		'%2e%2e',
		'%2E%2E',
		'%2e%2e%2f',
		'%2e%2e%5c',
		'%252e%252e%252f',
		'..%c0%af',
		'data/..\\..\\etc/passwd',
		'data/%2e%2e/secret',
		'data/.\x00./secret',
		'data/file%00.txt',
		'//\\..//\\',
		'a'.repeat(4096) + '/../b',
	]
	for item in adversarial {
		if item.contains('..') || item.to_lower().contains('%2e') || item.contains('\x00')
			|| item.contains('%00') {
			assert !is_path_allowed(['data'], item)
		}
	}
	mut prng := CapPrng{
		state: 0xfeedfacecafebeef
	}
	for _ in 0 .. 300 {
		raw := prng.bytes(256).bytestr()
		cleaned := clean_path(raw) or { continue }
		assert !cleaned.contains('\x00')
		for seg in cleaned.split('/') {
			assert seg != '..'
		}
	}
}

// test_fuzz_load_manifest_json exercises load_manifest_json against
// malformed, truncated, oversized, and randomized JSON payloads.
fn test_fuzz_load_manifest_json() {
	corpus := [
		'',
		'null',
		'true',
		'[]',
		'{"allow":[123]}',
		'{"allow":[{"command":"fs.read","expires":-1}]}',
		'{"allow":[{"command":"fs.read","effect":"bogus"}]}',
		'{"windows":[{"id":""}]}',
		'{"http_allowed_hosts":["https://example.com"]}',
		'{"capabilities":{"fs":{"scopes":["../escape"]}}}',
	]
	for item in corpus {
		_ = load_manifest_json(item) or { ManifestConfig{} }
	}
	mut prng := CapPrng{
		state: 0x0123456789abcdef
	}
	for _ in 0 .. 200 {
		raw := prng.bytes(512).bytestr()
		_ = load_manifest_json(raw) or { ManifestConfig{} }
	}
	oversized := '{"name":"' + 'a'.repeat(max_manifest_bytes + 16) + '"}'
	mut rejected := false
	load_manifest_json(oversized) or { rejected = err.msg().contains('exceeds') }
	assert rejected
}
