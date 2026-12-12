module adapters

import os
import vulpi.capabilities
import vulpi.ipc
import vulpi.plugins.fs
import vulpi.plugins.http
import vulpi.plugins.log

// make_test_root returns a unique temporary root and ensures it is empty.
fn make_test_root(name string) string {
	root := os.join_path(os.temp_dir(), 'vulpi_plugins_adapters_${name}_${os.getpid()}')
	os.rmdir_all(root) or {}
	return root
}

// grant_all returns a permission set granting every adapter command.
fn grant_all() capabilities.PermissionSet {
	mut perms := capabilities.new_permission_set()
	for command in [command_fs_read, command_fs_write, command_fs_list, command_log_write,
		command_os_info, command_storage_get, command_storage_set, command_storage_delete,
		command_i18n_locale, command_http_get] {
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
	adapters.register(mut router)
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
	assert router.dispatch(ipc.new_message('8', command_storage_set, 'theme\ndark'))! == 'ok'
	assert router.dispatch(ipc.new_message('9', command_storage_get, 'theme'))! == 'dark'
	assert os.exists(os.join_path(root, 'storage/theme.json'))
	assert router.dispatch(ipc.new_message('10', command_storage_delete, 'theme'))! == 'ok'
	locale := router.dispatch(ipc.new_message('11', command_i18n_locale, ''))!
	assert locale.starts_with('{"locale":"')
	assert locale.contains('"language":"')
	assert locale.contains('"timezone":"')
}

// test_denied_by_default_fails covers dispatch with no grants at all.
fn test_denied_by_default_fails() {
	root := make_test_root('denied')
	defer { os.rmdir_all(root) or {} }
	mut router, logger := make_router(root, capabilities.new_permission_set())!
	commands := [command_fs_read, command_fs_write, command_fs_list, command_log_write,
		command_os_info, command_storage_get, command_storage_set, command_storage_delete,
		command_i18n_locale, command_http_get]
	payloads := ['a.txt', 'a.txt\nx', '', 'hello', '', 'theme', 'theme\ndark', 'theme', '',
		'https://example.com/']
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

// make_http_router returns a router wired to a fake-fetcher HTTP client.
fn make_http_router(root string, perms capabilities.PermissionSet) !(ipc.Router, &log.Logger) {
	scoped := fs.new_scoped_fs(root)!
	mut logger := log.new_logger(.debug)
	client := http.HttpClient{
		allowed_hosts: ['example.com']
		fetch:         fake_http_ok
	}
	adapters := new_adapters_with_http(scoped, client, mut logger, perms, 'main', '')
	mut router := ipc.new_router()
	adapters.register(mut router)
	return router, &logger
}

// test_http_granted_dispatch_works covers granted `http.get` via a fake fetcher.
fn test_http_granted_dispatch_works() {
	root := make_test_root('http_granted')
	defer { os.rmdir_all(root) or {} }
	mut router, _ := make_http_router(root, grant_all())!
	assert router.has_handler(command_http_get)
	assert router.dispatch(ipc.new_message('1', command_http_get, 'https://example.com/x'))! == 'fetched:https://example.com/x'
	// The client allowlist still applies behind a granted capability.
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
