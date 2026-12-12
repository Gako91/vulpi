module adapters

import os
import vulpi.capabilities
import vulpi.ipc
import vulpi.plugins.fs
import vulpi.plugins.i18n
import vulpi.plugins.log
import vulpi.plugins.osinfo
import x.json2

// AdaptersPrng holds deterministic xorshift64 state for adapter fuzzing.
struct AdaptersPrng {
mut:
	state u64
}

// next advances the PRNG and returns the next 64-bit word.
fn (mut p AdaptersPrng) next() u64 {
	p.state ^= p.state << 13
	p.state ^= p.state >> 7
	p.state ^= p.state << 17
	return p.state
}

// next_str produces a deterministic pseudo-random byte string.
fn (mut p AdaptersPrng) next_str(max_len int) string {
	n := int(p.next() % u64(max_len + 1))
	mut out := []u8{len: n}
	for i in 0 .. n {
		out[i] = u8(p.next() & 0xff)
	}
	return out.bytestr()
}

// make_fuzz_router constructs an isolated granted router for fuzzing.
fn make_fuzz_router(root string) !(ipc.Router, &log.Logger) {
	mut perms := capabilities.new_permission_set()
	for cmd in [command_fs_read, command_fs_write, command_fs_write_bytes, command_fs_copy,
		command_storage_set, command_storage_has, command_http_get, command_http_request] {
		perms.grant(capabilities.Capability{
			window:  'main'
			command: cmd
		})
	}
	scoped := fs.new_scoped_fs(root)!
	mut logger := log.new_logger(.debug)
	ads := new_adapters(scoped, mut logger, perms, 'main', '')
	mut router := ipc.new_router()
	ads.register(mut router)
	return router, &logger
}

// test_fuzz_adapters_json_escaping_and_dispatch exercises JSON escaping
// and adapter dispatch against malformed, null-byte, and adversarial payloads.
fn test_fuzz_adapters_json_escaping_and_dispatch() {
	root := os.join_path(os.temp_dir(), 'vulpi_plugins_adapters_fuzz_${os.getpid()}')
	os.rmdir_all(root) or {}
	defer { os.rmdir_all(root) or {} }
	router, _ := make_fuzz_router(root)!

	adversarial := [
		'',
		'\x00',
		'"quote"\\backslash\n\r\t\x01\x1f',
		'../escape',
		'{"method":"TRACE","url":"https://example.com"}',
		'{"path":"../escape","data_b64":"Zm9v"}',
		'{"path":"ok.bin","data_b64":"not-base64!"}',
		'{"src":"../a","dst":"b"}',
	]
	for p in adversarial {
		for cmd in [command_fs_read, command_fs_write, command_fs_write_bytes, command_fs_copy,
			command_storage_set, command_storage_has, command_http_get, command_http_request] {
			_ = router.dispatch(ipc.new_message('f', cmd, p)) or { '' }
		}
	}

	mut prng := AdaptersPrng{
		state: 0xcafebabe87654321
	}
	for _ in 0 .. 100 {
		s := prng.next_str(96)
		os_json := encode_os_info_json(osinfo.Info{
			os_name:  s
			arch:     s
			hostname: s
			home_dir: s
			temp_dir: s
		})
		_ = json2.decode[OsInfoPayload](os_json)!
		loc_json := encode_i18n_locale_json(i18n.Info{
			locale:   i18n.Locale{
				raw:      s
				language: s
				region:   s
				encoding: s
			}
			timezone: s
		})
		_ = json2.decode[LocalePayload](loc_json)!
	}
}
