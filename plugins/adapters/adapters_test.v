module adapters

import encoding.base64
import os
import vulpi.capabilities
import vulpi.ipc
import vulpi.plugins.fs
import vulpi.plugins.http
import vulpi.plugins.i18n
import vulpi.plugins.log
import vulpi.plugins.oauth
import vulpi.plugins.osinfo
import vulpi.plugins.printing
import vulpi.plugins.process_info
import x.json2

// make_test_root returns a unique temporary root and ensures it is empty.
fn make_test_root(name string) string {
	root := os.join_path(os.temp_dir(), 'vulpi_plugins_adapters_${name}_${os.getpid()}')
	os.rmdir_all(root) or {}
	return root
}

// grant_all returns a permission set granting every adapter command.
fn grant_all() capabilities.PermissionSet {
	mut perms := capabilities.new_permission_set()
	for command in [command_fs_read, command_fs_write, command_fs_list, command_fs_stat,
		command_fs_mkdir, command_fs_remove, command_fs_copy, command_fs_read_bytes,
		command_fs_write_bytes, command_log_write, command_os_info, command_storage_get,
		command_storage_set, command_storage_delete, command_storage_has, command_storage_list,
		command_i18n_locale, command_i18n_native, command_http_get, command_http_request,
		command_localhost_status, command_localhost_start, command_localhost_stop, command_oauth_start,
		command_oauth_callback, command_power_info, command_connectivity_info, command_printing_print,
		command_printing_export_pdf, command_process_info] {
		perms.grant(capabilities.Capability{
			window:  'main'
			command: command
		})
	}
	return perms
}

// make_router returns a router and logger wired through granted adapters.
fn make_router(root string, perms capabilities.PermissionSet) !(ipc.Router, &log.Logger) {
	scoped := fs.new_scoped_fs(root)!
	mut logger := log.new_logger(.debug)
	adapters := new_adapters(scoped, mut logger, perms, 'main', '')
	mut router := ipc.new_router()
	adapters.register_with_specs(mut router)!
	return router, &logger
}

// test_granted_dispatch_works covers granted dispatch for every command.
fn test_granted_dispatch_works() {
	root := make_test_root('granted')
	defer { os.rmdir_all(root) or {} }
	mut router, logger := make_router(root, grant_all())!
	assert router.has_handler(command_fs_read)
	assert router.dispatch(ipc.new_message('1', command_fs_write, 'sub/hello.txt\nhello'))! == 'ok'
	assert router.dispatch(ipc.new_message('2', command_fs_read, 'sub/hello.txt'))! == 'hello'
	assert router.dispatch(ipc.new_message('3', command_fs_list, 'sub'))! == 'hello.txt'
	assert router.dispatch(ipc.new_message('4', command_fs_list, ''))! == 'sub'
	line := router.dispatch(ipc.new_message('5', command_log_write, 'warn: careful'))!
	assert line == 'level=warn message="careful"'
	assert logger.lines == ['level=warn message="careful"']
	line2 := router.dispatch(ipc.new_message('6', command_log_write, 'plain'))!
	assert line2 == 'level=info message="plain"'
	assert logger.len() == 2
	info := router.dispatch(ipc.new_message('7', command_os_info, ''))!
	assert info.starts_with('{"os_name":"')
	assert info.contains('"arch":"')
	assert info.contains('"cpu_cores":')
	assert info.contains('"config_dir":')
	assert router.dispatch(ipc.new_message('8', command_storage_set, 'theme\ndark'))! == 'ok'
	assert router.dispatch(ipc.new_message('9', command_storage_get, 'theme'))! == 'dark'
	assert router.dispatch(ipc.new_message('9b', command_storage_has, 'theme'))! == 'true'
	assert router.dispatch(ipc.new_message('9c', command_storage_list, ''))! == '["theme"]'
	assert os.exists(os.join_path(root, 'storage/theme.json'))
	assert router.dispatch(ipc.new_message('10', command_storage_delete, 'theme'))! == 'ok'
	locale := router.dispatch(ipc.new_message('11', command_i18n_locale, ''))!
	assert locale.starts_with('{"locale":"')
	assert locale.contains('"language":"')
	assert locale.contains('"timezone":"')
	nat_locale := router.dispatch(ipc.new_message('11b', command_i18n_native, ''))!
	assert nat_locale.starts_with('{"locale":"')

	// Extended fs commands via adapter.
	assert router.dispatch(ipc.new_message('12', command_fs_mkdir, 'bin'))! == 'ok'
	b64 := base64.encode([u8(1), 2, 3, 255])
	assert router.dispatch(ipc.new_message('13', command_fs_write_bytes, '{"path":"bin/a.bin","data_b64":"${b64}"}'))! == 'ok'
	read_b := router.dispatch(ipc.new_message('14', command_fs_read_bytes, 'bin/a.bin'))!
	assert read_b.contains(b64)
	assert router.dispatch(ipc.new_message('15', command_fs_copy, '{"src":"bin/a.bin","dst":"bin/b.bin"}'))! == 'ok'
	st_json := router.dispatch(ipc.new_message('16', command_fs_stat, 'bin/b.bin'))!
	st := json2.decode[fs.FileStat](st_json)!
	assert st.is_file
	assert st.size == 4
	assert router.dispatch(ipc.new_message('17', command_fs_remove, 'bin/b.bin'))! == 'ok'
}

// test_new_non_reserved_plugin_adapters covers localhost, oauth, power, connectivity, printing, and process_info.
fn test_new_non_reserved_plugin_adapters() {
	root := make_test_root('new_plugins')
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(root)!
	scoped := fs.new_scoped_fs(root)!
	mut logger := log.new_logger(.debug)
	ads := new_adapters(scoped, mut logger, grant_all(), 'main', '')
	defer { ads.close_resources() }
	ads.set_print_manager(printing.PrintManager{
		print_fn:      fn (opts printing.PrintOptions) !printing.PrintResult {
			return printing.PrintResult{ ok: true, detail: 'ok:${opts.copies}' }
		}
		export_pdf_fn: fn (opts printing.PdfExportOptions) !printing.PrintResult {
			return printing.PrintResult{ ok: true, output_path: opts.output_path, bytes_written: 42 }
		}
	})
	mut router := ipc.new_router()
	ads.register_with_specs(mut router)!

	// localhost start -> status -> stop
	st0 := json2.decode[LocalhostStatusPayload](router.dispatch(ipc.new_message('l0', command_localhost_status, ''))!)!
	assert !st0.running
	st1 := json2.decode[LocalhostStatusPayload](router.dispatch(ipc.new_message('l1', command_localhost_start, '{}'))!)!
	assert st1.running
	assert st1.port > 0
	assert st1.base_url.contains('127.0.0.1:${st1.port}')
	st2 := json2.decode[LocalhostStatusPayload](router.dispatch(ipc.new_message('l2', command_localhost_stop, ''))!)!
	assert !st2.running

	// oauth start -> callback
	req_json := router.dispatch(ipc.new_message('o1', command_oauth_start, '{"client_id":"cid","auth_endpoint":"https://id.example.com/auth","token_endpoint":"https://id.example.com/token","redirect_uri":"http://127.0.0.1:4200/callback","scopes":["openid"]}'))!
	req := json2.decode[oauth.AuthorizationRequest](req_json)!
	assert req.code_challenge_method == 'S256'
	cb_payload := json2.encode(OAuthCallbackInput{ state: req.state, code: 'code-77' })
	exch_json := router.dispatch(ipc.new_message('o2', command_oauth_callback, cb_payload))!
	exch := json2.decode[oauth.TokenExchangeRequest](exch_json)!
	assert exch.code == 'code-77'
	assert exch.code_verifier == req.code_verifier

	// power.info
	pwr := json2.decode[PowerInfoPayload](router.dispatch(ipc.new_message('p1', command_power_info, ''))!)!
	assert pwr.platform_supported

	// connectivity.info
	conn := json2.decode[ConnectivityPayload](router.dispatch(ipc.new_message('c1', command_connectivity_info, ''))!)!
	assert conn.interfaces.len >= 1

	// printing.print & printing.export_pdf
	pr := json2.decode[printing.PrintResult](router.dispatch(ipc.new_message('pr1', command_printing_print, '{"copies":2}'))!)!
	assert pr.ok
	assert pr.detail == 'ok:2'
	pdf := json2.decode[printing.PrintResult](router.dispatch(ipc.new_message('pr2', command_printing_export_pdf, '{"output_path":"out.pdf"}'))!)!
	assert pdf.ok
	assert pdf.bytes_written == 42

	// process.info
	pi := json2.decode[process_info.ProcessInfo](router.dispatch(ipc.new_message('ps1', command_process_info, ''))!)!
	assert pi.pid == os.getpid()
	assert pi.executable != ''
}

// test_json_escaping_in_os_info_and_i18n_locale verifies quotes,
// backslashes, control characters, and Unicode are properly escaped.
fn test_json_escaping_in_os_info_and_i18n_locale() {
	tricky_os := osinfo.Info{
		os_name:  'linux'
		arch:     'amd64'
		hostname: 'box"quoted\\host\nline'
		home_dir: 'C:\\Users\\Alice "A"\\ホーム'
		temp_dir: '/tmp/a\tb'
	}
	encoded_os := encode_os_info_json(tricky_os)
	decoded_os := json2.decode[OsInfoPayload](encoded_os)!
	assert decoded_os.hostname == tricky_os.hostname
	assert decoded_os.home_dir == tricky_os.home_dir
	assert decoded_os.temp_dir == tricky_os.temp_dir

	tricky_i18n := i18n.Info{
		locale:   i18n.Locale{
			raw:      'es_AR.UTF-8'
			language: 'es'
			region:   'AR'
			encoding: 'UTF-8'
		}
		timezone: 'America/Buenos_"Aires"\\Test\n1'
	}
	encoded_i18n := encode_i18n_locale_json(tricky_i18n)
	decoded_i18n := json2.decode[LocalePayload](encoded_i18n)!
	assert decoded_i18n.locale == 'es-AR'
	assert decoded_i18n.timezone == tricky_i18n.timezone
}

// test_command_specs_covers_all_non_reserved_plugins verifies TS codegen coverage.
fn test_command_specs_covers_all_non_reserved_plugins() {
	specs := command_specs()
	assert specs.len == 30
	ts := ipc.generate_typescript_bindings(specs)
	for expected in ['fsRead', 'fsWrite', 'fsStat', 'storageGet', 'storageSet', 'httpGet', 'httpRequest',
		'logWrite', 'osInfo', 'i18nLocale', 'i18nNative', 'localhostStatus', 'localhostStart',
		'localhostStop', 'oauthStart', 'oauthCallback', 'powerInfo', 'connectivityInfo', 'printingPrint',
		'printingExportPdf', 'processInfo'] {
		assert ts.contains(expected), 'missing TS binding for ${expected}'
	}
}

// test_denied_by_default_fails covers dispatch with no grants at all.
fn test_denied_by_default_fails() {
	root := make_test_root('denied')
	defer { os.rmdir_all(root) or {} }
	mut router, logger := make_router(root, capabilities.new_permission_set())!
	commands := [command_fs_read, command_fs_write, command_fs_list, command_fs_stat, command_fs_mkdir,
		command_fs_remove, command_fs_copy, command_fs_read_bytes, command_fs_write_bytes,
		command_log_write, command_os_info, command_storage_get, command_storage_set,
		command_storage_delete, command_storage_has, command_storage_list, command_i18n_locale,
		command_i18n_native, command_http_get, command_http_request, command_localhost_status,
		command_localhost_start, command_localhost_stop, command_oauth_start, command_oauth_callback,
		command_power_info, command_connectivity_info, command_printing_print,
		command_printing_export_pdf, command_process_info]
	payloads := ['a.txt', 'a.txt\nx', '', 'a.txt', 'd', 'a.txt', 'a.txt\nb.txt', 'a.txt',
		'{"path":"a.txt","data_b64":""}', 'hello', '', 'theme', 'theme\ndark', 'theme', 'theme',
		'', '', '', 'https://example.com/', '{"method":"POST","url":"https://example.com/"}', '',
		'{}', '', '{}', '{"state":"s"}', '', '', '{}', '{"output_path":"a.pdf"}', '']
	for i, command in commands {
		payload := payloads[i]
		router.dispatch(ipc.new_message('1', command, payload)) or {
			assert err.msg().contains('capability denied')
			continue
		}
		assert false, 'expected capability denied for ${command}'
	}
	assert logger.len() == 0
	assert !os.exists(os.join_path(root, 'a.txt'))
}

// test_partial_grant_denies_other_commands covers per-command gating.
fn test_partial_grant_denies_other_commands() {
	root := make_test_root('partial')
	defer { os.rmdir_all(root) or {} }
	mut perms := capabilities.new_permission_set()
	perms.grant(capabilities.Capability{
		window:  'main'
		command: command_fs_read
	})
	mut router, _ := make_router(root, perms)!
	router.dispatch(ipc.new_message('1', command_fs_write, 'a.txt\nx')) or {
		assert err.msg().contains('capability denied')
		router.dispatch(ipc.new_message('2', command_os_info, '')) or {
			assert err.msg().contains('capability denied')
			return
		}
		assert false, 'expected capability denied for os.info'
	}
	assert false, 'expected capability denied for fs.write'
}

// test_fs_traversal_through_adapter_denied covers traversal via IPC.
fn test_fs_traversal_through_adapter_denied() {
	root := make_test_root('traversal')
	defer { os.rmdir_all(root) or {} }
	escape := os.join_path(os.dir(root), 'escape.txt')
	os.rm(escape) or {}
	defer { os.rm(escape) or {} }
	mut router, _ := make_router(root, grant_all())!
	commands := [command_fs_write, command_fs_write, command_fs_read, command_fs_list, command_fs_read]
	payloads := ['../escape.txt\nx', 'sub/../../escape.txt\nx', '../escape.txt', '..', '/etc/passwd']
	for i, command in commands {
		payload := payloads[i]
		router.dispatch(ipc.new_message('1', command, payload)) or {
			assert err.msg().contains('denied')
			continue
		}
		assert false, 'expected traversal denied for ${command} ${payload}'
	}
	assert !os.exists(escape)
}

// test_fs_write_requires_path_and_content_line covers payload limits.
fn test_fs_write_requires_path_and_content_line() {
	root := make_test_root('payload')
	defer { os.rmdir_all(root) or {} }
	mut router, _ := make_router(root, grant_all())!
	router.dispatch(ipc.new_message('1', command_fs_write, 'no-newline')) or {
		assert err.msg().contains('fs.write payload')
		return
	}
	assert false, 'expected fs.write payload error'
}

// test_storage_traversal_through_adapter_denied covers traversal via IPC.
fn test_storage_traversal_through_adapter_denied() {
	root := make_test_root('storage_traversal')
	defer { os.rmdir_all(root) or {} }
	mut router, _ := make_router(root, grant_all())!
	for payload in ['../escape\nx', 'a/b\nx', '..\nx'] {
		router.dispatch(ipc.new_message('1', command_storage_set, payload)) or { continue }
		assert false, 'expected storage key to be denied: ${payload}'
	}
	router.dispatch(ipc.new_message('2', command_storage_get, '../escape')) or {
		assert err.msg().contains('traversal') || err.msg().contains('separator')
		return
	}
	assert false, 'expected storage traversal get to be denied'
}

// test_storage_partial_grant_denies_other_commands covers per-command gating.
fn test_storage_partial_grant_denies_other_commands() {
	root := make_test_root('storage_partial')
	defer { os.rmdir_all(root) or {} }
	mut perms := capabilities.new_permission_set()
	perms.grant(capabilities.Capability{
		window:  'main'
		command: command_storage_get
	})
	mut router, _ := make_router(root, perms)!
	router.dispatch(ipc.new_message('1', command_storage_set, 'theme\ndark')) or {
		assert err.msg().contains('capability denied')
		router.dispatch(ipc.new_message('2', command_i18n_locale, '')) or {
			assert err.msg().contains('capability denied')
			return
		}
		assert false, 'expected capability denied for i18n.locale'
	}
	assert false, 'expected capability denied for storage.set'
}

// fake_http_ok returns a small body without touching the network.
fn fake_http_ok(url string) !string {
	return 'fetched:${url}'
}

// fake_http_req echoes method and body without touching the network.
fn fake_http_req(opts http.RequestOptions, _limit int) !http.HttpResponse {
	return http.HttpResponse{
		status_code: 200
		body:        '${opts.method}:${opts.url}:${opts.body}'
	}
}

// make_http_router returns a router wired to a fake-fetcher HTTP client.
fn make_http_router(root string, perms capabilities.PermissionSet) !(ipc.Router, &log.Logger) {
	scoped := fs.new_scoped_fs(root)!
	mut logger := log.new_logger(.debug)
	client := http.HttpClient{
		allowed_hosts: ['example.com']
		fetch:         fake_http_ok
		request_fn:    fake_http_req
	}
	adapters := new_adapters_with_http(scoped, client, mut logger, perms, 'main', '')
	mut router := ipc.new_router()
	adapters.register(mut router)
	return router, &logger
}

// test_http_granted_dispatch_works covers granted `http.get` and `http.request`.
fn test_http_granted_dispatch_works() {
	root := make_test_root('http_granted')
	defer { os.rmdir_all(root) or {} }
	mut router, _ := make_http_router(root, grant_all())!
	assert router.has_handler(command_http_get)
	assert router.dispatch(ipc.new_message('1', command_http_get, 'https://example.com/x'))! == 'fetched:https://example.com/x'
	resp_raw := router.dispatch(ipc.new_message('1b', command_http_request, '{"method":"POST","url":"https://example.com/p","body":"hi"}'))!
	resp := json2.decode[http.HttpResponse](resp_raw)!
	assert resp.status_code == 200
	assert resp.body == 'post:https://example.com/p:hi'

	router.dispatch(ipc.new_message('2', command_http_get, 'https://other.com/')) or {
		assert err.msg().contains('host not allowed')
		return
	}
	assert false, 'expected host not allowed'
}

// test_http_denied_by_default_fails covers `http.get` with no grants.
fn test_http_denied_by_default_fails() {
	root := make_test_root('http_denied')
	defer { os.rmdir_all(root) or {} }
	mut router, _ := make_http_router(root, capabilities.new_permission_set())!
	router.dispatch(ipc.new_message('1', command_http_get, 'https://example.com/')) or {
		assert err.msg().contains('capability denied')
		return
	}
	assert false, 'expected capability denied for http.get'
}

// test_http_partial_grant_denies_other_commands covers per-command gating.
fn test_http_partial_grant_denies_other_commands() {
	root := make_test_root('http_partial')
	defer { os.rmdir_all(root) or {} }
	mut perms := capabilities.new_permission_set()
	perms.grant(capabilities.Capability{
		window:  'main'
		command: command_http_get
	})
	mut router, _ := make_http_router(root, perms)!
	assert router.dispatch(ipc.new_message('1', command_http_get, 'https://example.com/'))! == 'fetched:https://example.com/'
	router.dispatch(ipc.new_message('2', command_fs_read, 'a.txt')) or {
		assert err.msg().contains('capability denied')
		return
	}
	assert false, 'expected capability denied for fs.read'
}

// test_i18n_locale_uses_environment covers locale detection via IPC.
fn test_i18n_locale_uses_environment() {
	root := make_test_root('i18n')
	defer { os.rmdir_all(root) or {} }
	old_lang := os.getenv('LANG')
	old_lc_all := os.getenv('LC_ALL')
	old_tz := os.getenv('TZ')
	defer {
		if old_lang == '' { os.unsetenv('LANG') } else { os.setenv('LANG', old_lang, true) }
		if old_lc_all == '' { os.unsetenv('LC_ALL') } else { os.setenv('LC_ALL', old_lc_all, true) }
		if old_tz == '' { os.unsetenv('TZ') } else { os.setenv('TZ', old_tz, true) }
	}
	os.unsetenv('LC_ALL')
	os.setenv('LANG', 'en-US', true)
	os.setenv('TZ', 'Europe/Madrid', true)
	mut router, _ := make_router(root, grant_all())!
	got := router.dispatch(ipc.new_message('1', command_i18n_locale, ''))!
	assert got == '{"locale":"en-US","language":"en","region":"US","encoding":"","timezone":"Europe/Madrid"}'
}
