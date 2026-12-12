module fs

import os

// FsPrng holds deterministic xorshift64 state for fs fuzzing.
struct FsPrng {
mut:
	state u64
}

// next advances the PRNG and returns the next 64-bit value.
fn (mut p FsPrng) next() u64 {
	p.state ^= p.state << 13
	p.state ^= p.state >> 7
	p.state ^= p.state << 17
	return p.state
}

// next_str builds a deterministic pseudo-random string.
fn (mut p FsPrng) next_str(max_len int) string {
	n := int(p.next() % u64(max_len + 1))
	mut out := []u8{len: n}
	for i in 0 .. n {
		out[i] = u8(p.next() & 0xff)
	}
	return out.bytestr()
}

// test_fuzz_clean_relative_and_resolve exercises fs path cleaning and
// containment resolution against adversarial and PRNG-generated paths.
fn test_fuzz_clean_relative_and_resolve() {
	root := os.join_path(os.temp_dir(), 'vulpi_plugins_fs_fuzz_${os.getpid()}')
	os.rmdir_all(root) or {}
	defer { os.rmdir_all(root) or {} }
	scoped := new_scoped_fs(root)!

	bad := [
		'../x',
		'..\\x',
		'a/../../b',
		'/etc/passwd',
		'\\Windows\\System32',
		'C:\\secret.txt',
		'D:/secret',
		'file\x00.txt',
		'sub/\x00/file',
		'..',
		'a/..',
	]
	for path in bad {
		mut failed := false
		_ = scoped.resolve(path) or {
			failed = true
			''
		}
		assert failed, 'expected resolve to deny "${path}"'
	}

	mut prng := FsPrng{
		state: 0xa5a5a5a55a5a5a5a
	}
	for _ in 0 .. 250 {
		candidate := prng.next_str(128)
		cleaned := clean_relative(candidate) or { continue }
		assert !cleaned.starts_with('/')
		assert !cleaned.contains('\x00')
		for seg in cleaned.split('/') {
			assert seg != '..'
		}
		_ = scoped.resolve(candidate) or { '' }
	}
}
