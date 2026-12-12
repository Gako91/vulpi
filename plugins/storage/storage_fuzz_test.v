module storage

import os

// StoragePrng holds deterministic xorshift64 state for storage fuzzing.
struct StoragePrng {
mut:
	state u64
}

// next advances the PRNG and returns the next 64-bit word.
fn (mut p StoragePrng) next() u64 {
	p.state ^= p.state << 13
	p.state ^= p.state >> 7
	p.state ^= p.state << 17
	return p.state
}

// next_str generates a deterministic pseudo-random string.
fn (mut p StoragePrng) next_str(max_len int) string {
	n := int(p.next() % u64(max_len + 1))
	mut out := []u8{len: n}
	for i in 0 .. n {
		out[i] = u8(p.next() & 0xff)
	}
	return out.bytestr()
}

// test_fuzz_validate_key_and_json_codec exercises validate_key,
// encode_json_string, and decode_json_string against adversarial inputs.
fn test_fuzz_validate_key_and_json_codec() {
	bad_keys := [
		'',
		' ',
		'a\x00b',
		'../secret',
		'..\\secret',
		'a/b',
		'a\\b',
		'C:key',
		'a..b',
		'key\n',
		'key\t',
		'%2e%2e',
	]
	for k in bad_keys {
		mut failed := false
		validate_key(k) or { failed = true }
		assert failed, 'expected invalid key rejected: "${k}"'
	}

	mut prng := StoragePrng{
		state: 0xdeadbeef12345678
	}
	for _ in 0 .. 250 {
		raw := prng.next_str(128)
		validate_key(raw) or {}
		_ = decode_json_string(raw) or { '' }
		encoded := encode_json_string(raw)
		decoded := decode_json_string(encoded)!
		assert decoded == raw
	}

	root := os.join_path(os.temp_dir(), 'vulpi_plugins_storage_fuzz_${os.getpid()}')
	os.rmdir_all(root) or {}
	defer { os.rmdir_all(root) or {} }
	store := new_store(root)!
	store.set('tricky', 'quote:" backslash:\\ ctrl:\x01\x1f nl:\n')!
	assert store.get('tricky')! == 'quote:" backslash:\\ ctrl:\x01\x1f nl:\n'
}
