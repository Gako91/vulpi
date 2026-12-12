// Module vulpi.plugins.adapters provides IPC command adapters that make
// the official plugins callable through the vulpi.ipc bridge. Naming:
// this directory is `vulpi/plugins/adapters/`, so following the sibling
// rule (`vulpi/plugins` is `vulpi.plugins`), the manifest name and import
// path are `vulpi.plugins.adapters`; the V module declaration is the last
// segment, `adapters`.
//
// Commands are registered on a `vulpi.ipc.Router` under the
// `vulpi.capabilities` command names `fs.read`, `fs.write`, `fs.list`,
// `log.write`, `os.info`, `storage.get`, `storage.set`, `storage.delete`,
// `i18n.locale`, and `http.get`. Every handler is deny-by-default: it first
// checks the adapter `PermissionSet` for its command, the adapter window,
// and the adapter origin, and it returns an error without touching the
// plugin when the check fails. Registering a handler grants nothing.
//
// Payloads are strings, not JSON. The simple formats are:
//   - `fs.read`: the payload is the relative path itself.
//   - `fs.write`: the payload is `<path>\n<content>`; the content may
//     contain newlines, but the path must fit on the first line, so a
//     path can never contain a newline.
//   - `fs.list`: the payload is the relative path, or empty for the root.
//   - `log.write`: the payload is the message, optionally prefixed with
//     `debug:`, `info:`, `warn:`, or `error:` to select the level. A
//     message that itself starts with one of those words followed by a
//     colon is therefore always read as a level prefix.
//   - `os.info`: the payload is ignored.
//   - `storage.get`: the payload is the storage key itself.
//   - `storage.set`: the payload is `<key>\n<value>`; the value may
//     contain newlines, but the key must fit on the first line.
//   - `storage.delete`: the payload is the storage key itself.
//   - `i18n.locale`: the payload is ignored.
//   - `http.get`: the payload is the URL itself, validated by the
//     `vulpi.plugins.http` client (allowlist, scheme, size cap).
// Results are strings too: file contents for `fs.read`, entries joined
// by `\n` for `fs.list`, the rendered log line for `log.write`, `ok`
// for `fs.write`, `ok` for `storage.set` and `storage.delete`, the
// stored value for `storage.get`, the fetched body for `http.get`, and
// a flat JSON object for `os.info` and `i18n.locale`. The `os.info`
// JSON values are inserted without escaping, so a host name or path
// containing a quote or a backslash would not be valid JSON; this is a
// documented limit of the simple string format, not a general JSON
// encoder.
module adapters

import vulpi.capabilities
import vulpi.ipc
import vulpi.plugins.fs
import vulpi.plugins.http
import vulpi.plugins.i18n
import vulpi.plugins.log
import vulpi.plugins.osinfo
import vulpi.plugins.storage

// command_fs_read is the capability and IPC command name for reading a file.
pub const command_fs_read = 'fs.read'

// command_fs_write is the capability and IPC command name for writing a file.
pub const command_fs_write = 'fs.write'

// command_fs_list is the capability and IPC command name for listing a directory.
pub const command_fs_list = 'fs.list'

// command_log_write is the capability and IPC command name for writing a log entry.
pub const command_log_write = 'log.write'

// command_os_info is the capability and IPC command name for host information.
pub const command_os_info = 'os.info'

// command_storage_get is the capability and IPC command name for reading a storage value.
pub const command_storage_get = 'storage.get'

// command_storage_set is the capability and IPC command name for writing a storage value.
pub const command_storage_set = 'storage.set'

// command_storage_delete is the capability and IPC command name for deleting a storage value.
pub const command_storage_delete = 'storage.delete'

// command_i18n_locale is the capability and IPC command name for locale information.
pub const command_i18n_locale = 'i18n.locale'

// command_http_get is the capability and IPC command name for an allowlisted HTTP GET.
pub const command_http_get = 'http.get'

// Adapters holds the plugin handles and the capability gate shared by
// every IPC handler. The logger is held by reference, so entries written
// through the adapter are visible in the caller's logger sink.
pub struct Adapters {
pub:
	// scoped is the scoped filesystem the fs commands are confined to.
	scoped fs.ScopedFs
	// store is the file-backed key-value store storage commands use.
	store storage.Store
	// http_client is the allowlisted HTTP client `http.get` uses. The
	// zero client denies every URL, because its allowlist is empty.
	http_client http.HttpClient
	// perms is the deny-by-default permission set checked per command.
	perms capabilities.PermissionSet
	// window is the window name requests are checked for.
	window string
	// origin is the origin requests are checked for.
	origin string
pub mut:
	// logger is the logger the log command writes to, by reference.
	logger &log.Logger
}

// new_adapters returns Adapters for `scoped`, `logger`, and `perms`,
// checked for window `window` and origin `origin`. An empty permission
// set denies every command.
pub fn new_adapters(scoped fs.ScopedFs, mut logger log.Logger, perms capabilities.PermissionSet, window string, origin string) Adapters {
	store := storage.new_store('${scoped.root}/storage') or { storage.Store{} }
	return new_adapters_with_store(scoped, store, mut logger, perms, window, origin)
}

// new_adapters_with_store returns Adapters like `new_adapters`, but with
// an explicit storage `store` instead of one derived from `scoped`.
pub fn new_adapters_with_store(scoped fs.ScopedFs, store storage.Store, mut logger log.Logger, perms capabilities.PermissionSet, window string, origin string) Adapters {
	return Adapters{
		scoped:      scoped
		store:       store
		http_client: http.HttpClient{}
		logger:      &logger
		perms:       perms
		window:      window
		origin:      origin
	}
}

// new_adapters_with_http returns Adapters like `new_adapters`, but with
// an explicit HTTP `client` for `http.get` instead of the deny-all zero
// client. Tests pass a client with a fake fetcher here.
pub fn new_adapters_with_http(scoped fs.ScopedFs, client http.HttpClient, mut logger log.Logger, perms capabilities.PermissionSet, window string, origin string) Adapters {
	store := storage.new_store('${scoped.root}/storage') or { storage.Store{} }
	return Adapters{
		scoped:      scoped
		store:       store
		http_client: client
		logger:      &logger
		perms:       perms
		window:      window
		origin:      origin
	}
}

// require_capability returns an error unless the permission set allows
// `command` for the adapter window and origin.
pub fn (a Adapters) require_capability(command string) ! {
	if !a.perms.check(command, a.window, a.origin) {
		return error('vulpi.plugins.adapters: capability denied for command "${command}"')
	}
}

// register registers every plugin command on `router`.
pub fn (a Adapters) register(mut router ipc.Router) {
	register_fs(mut router, a)
	register_log(mut router, a)
	register_osinfo(mut router, a)
	register_storage(mut router, a)
	register_i18n(mut router, a)
	register_http(mut router, a)
}

// register_fs registers `fs.read`, `fs.write`, and `fs.list` on `router`.
pub fn register_fs(mut router ipc.Router, a Adapters) {
	router.register(command_fs_read, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_read(msg)!
	})
	router.register(command_fs_write, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_write(msg)!
	})
	router.register(command_fs_list, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_list(msg)!
	})
}

// register_log registers `log.write` on `router`.
pub fn register_log(mut router ipc.Router, a Adapters) {
	router.register(command_log_write, fn [a] (msg ipc.Message) !string {
		return a.handle_log_write(msg)!
	})
}

// register_osinfo registers `os.info` on `router`.
pub fn register_osinfo(mut router ipc.Router, a Adapters) {
	router.register(command_os_info, fn [a] (msg ipc.Message) !string {
		return a.handle_os_info(msg)!
	})
}

// handle_fs_read handles `fs.read`: the payload is the relative path and
// the result is the file contents. It returns an error when the command
// is not granted or the scoped read fails, including path traversal.
pub fn (a Adapters) handle_fs_read(msg ipc.Message) !string {
	a.require_capability(command_fs_read)!
	return a.scoped.read(msg.payload.trim_space())!
}

// handle_fs_write handles `fs.write`: the payload is `<path>\n<content>`
// and the result is `ok`. It returns an error when the command is not
// granted, the payload has no content line, or the scoped write fails,
// including path traversal.
pub fn (a Adapters) handle_fs_write(msg ipc.Message) !string {
	a.require_capability(command_fs_write)!
	path, content := split_write_payload(msg.payload)!
	a.scoped.write(path, content)!
	return 'ok'
}

// handle_fs_list handles `fs.list`: the payload is the relative path (or
// empty for the root) and the result is the entry names joined by `\n`.
// It returns an error when the command is not granted or the scoped list
// fails, including path traversal.
pub fn (a Adapters) handle_fs_list(msg ipc.Message) !string {
	a.require_capability(command_fs_list)!
	entries := a.scoped.list(msg.payload.trim_space())!
	return entries.join('\n')
}

// handle_log_write handles `log.write`: the payload is the message with
// an optional level prefix, and the result is the rendered log line. It
// returns an error when the command is not granted or the entry is below
// the logger minimum level.
pub fn (a Adapters) handle_log_write(msg ipc.Message) !string {
	a.require_capability(command_log_write)!
	level, message := parse_log_payload(msg.payload)
	mut logger := a.logger
	accepted := match level {
		.debug { logger.debug(message, []) }
		.info { logger.info(message, []) }
		.warn { logger.warn(message, []) }
		.error { logger.error(message, []) }
	}
	if !accepted {
		return error('vulpi.plugins.adapters: log entry below minimum level "${log.level_name(level)}"')
	}
	return a.logger.lines.last()
}

// handle_os_info handles `os.info`: the payload is ignored and the result
// is a flat JSON object with the host information, without escaping.
pub fn (a Adapters) handle_os_info(_msg ipc.Message) !string {
	a.require_capability(command_os_info)!
	info := osinfo.info()
	return '{"os_name":"${info.os_name}","arch":"${info.arch}","hostname":"${info.hostname}","home_dir":"${info.home_dir}","temp_dir":"${info.temp_dir}"}'
}

// register_storage registers `storage.get`, `storage.set`, and `storage.delete` on `router`.
pub fn register_storage(mut router ipc.Router, a Adapters) {
	router.register(command_storage_get, fn [a] (msg ipc.Message) !string {
		return a.handle_storage_get(msg)!
	})
	router.register(command_storage_set, fn [a] (msg ipc.Message) !string {
		return a.handle_storage_set(msg)!
	})
	router.register(command_storage_delete, fn [a] (msg ipc.Message) !string {
		return a.handle_storage_delete(msg)!
	})
}

// register_i18n registers `i18n.locale` on `router`.
pub fn register_i18n(mut router ipc.Router, a Adapters) {
	router.register(command_i18n_locale, fn [a] (msg ipc.Message) !string {
		return a.handle_i18n_locale(msg)!
	})
}

// handle_storage_get handles `storage.get`: the payload is the key and
// the result is the stored value. It returns an error when the command
// is not granted, the key is invalid, or no entry exists.
pub fn (a Adapters) handle_storage_get(msg ipc.Message) !string {
	a.require_capability(command_storage_get)!
	return a.store.get(msg.payload.trim_space())!
}

// handle_storage_set handles `storage.set`: the payload is
// `<key>\n<value>` and the result is `ok`. It returns an error when the
// command is not granted, the payload has no value line, or the key is
// invalid (including path traversal).
pub fn (a Adapters) handle_storage_set(msg ipc.Message) !string {
	a.require_capability(command_storage_set)!
	key, value := split_storage_payload(msg.payload)!
	a.store.set(key, value)!
	return 'ok'
}

// handle_storage_delete handles `storage.delete`: the payload is the
// key and the result is `ok`. It returns an error when the command is
// not granted, the key is invalid, or no entry exists.
pub fn (a Adapters) handle_storage_delete(msg ipc.Message) !string {
	a.require_capability(command_storage_delete)!
	a.store.delete(msg.payload.trim_space())!
	return 'ok'
}

// register_http registers `http.get` on `router`.
pub fn register_http(mut router ipc.Router, a Adapters) {
	router.register(command_http_get, fn [a] (msg ipc.Message) !string {
		return a.handle_http_get(msg)!
	})
}

// handle_http_get handles `http.get`: the payload is the URL and the
// result is the fetched body. It returns an error when the command is
// not granted or the client denies or fails the fetch, including a
// host outside the client allowlist.
pub fn (a Adapters) handle_http_get(msg ipc.Message) !string {
	a.require_capability(command_http_get)!
	return a.http_client.get(msg.payload.trim_space())!
}

// handle_i18n_locale handles `i18n.locale`: the payload is ignored and
// the result is a flat JSON object with the detected locale and
// timezone, without escaping (same limit as `os.info`).
pub fn (a Adapters) handle_i18n_locale(_msg ipc.Message) !string {
	a.require_capability(command_i18n_locale)!
	got := i18n.info()
	locale := got.locale
	return '{"locale":"${locale.locale_name()}","language":"${locale.language}","region":"${locale.region}","encoding":"${locale.encoding}","timezone":"${got.timezone}"}'
}

// split_storage_payload splits a `storage.set` payload at its first newline.
fn split_storage_payload(payload string) !(string, string) {
	nl := payload.index('\n') or {
		return error('vulpi.plugins.adapters: storage.set payload must be "<key>\\n<value>"')
	}
	key := payload[..nl].trim_space()
	if key == '' {
		return error('vulpi.plugins.adapters: storage.set payload key must not be empty')
	}
	return key, payload[nl + 1..]
}

// split_write_payload splits an `fs.write` payload at its first newline.
fn split_write_payload(payload string) !(string, string) {
	nl := payload.index('\n') or {
		return error('vulpi.plugins.adapters: fs.write payload must be "<path>\\n<content>"')
	}
	path := payload[..nl].trim_space()
	if path == '' {
		return error('vulpi.plugins.adapters: fs.write payload path must not be empty')
	}
	return path, payload[nl + 1..]
}

// parse_log_payload splits an optional level prefix from a log message.
fn parse_log_payload(payload string) (log.Level, string) {
	if payload.starts_with('debug:') {
		return log.Level.debug, payload['debug:'.len..].trim_space()
	}
	if payload.starts_with('info:') {
		return log.Level.info, payload['info:'.len..].trim_space()
	}
	if payload.starts_with('warn:') {
		return log.Level.warn, payload['warn:'.len..].trim_space()
	}
	if payload.starts_with('error:') {
		return log.Level.error, payload['error:'.len..].trim_space()
	}
	return log.Level.info, payload
}
