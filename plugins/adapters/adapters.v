// Module vulpi.plugins.adapters provides IPC command adapters that make
// the official non-reserved plugins callable through the vulpi.ipc
// bridge, alongside canonical `ipc.CommandSpec` descriptors for
// TypeScript and JSON Schema codegen.
//
// Every handler is deny-by-default: it first checks the adapter
// `PermissionSet` for its command, the adapter window, and the adapter
// origin, and it returns an error without touching the plugin when the
// check fails. Registering a handler grants nothing.
//
// All structured JSON responses (`os.info`, `i18n.locale`, `fs.stat`,
// `fs.read_bytes`, `storage.list`, `http.request`) are serialized via
// `x.json2` so quotes, backslashes, control characters, and Unicode are
// always escaped into valid JSON.
module adapters

import encoding.base64
import vulpi.capabilities
import vulpi.ipc
import vulpi.plugins.fs
import vulpi.plugins.http
import vulpi.plugins.i18n
import vulpi.plugins.log
import vulpi.plugins.osinfo
import vulpi.plugins.storage
import x.json2

// command_fs_read is the capability and IPC command name for reading a file.
pub const command_fs_read = 'fs.read'

// command_fs_write is the capability and IPC command name for writing a file.
pub const command_fs_write = 'fs.write'

// command_fs_list is the capability and IPC command name for listing a directory.
pub const command_fs_list = 'fs.list'

// command_fs_stat is the capability and IPC command name for inspecting file metadata.
pub const command_fs_stat = 'fs.stat'

// command_fs_mkdir is the capability and IPC command name for creating directories.
pub const command_fs_mkdir = 'fs.mkdir'

// command_fs_remove is the capability and IPC command name for deleting a file or empty directory.
pub const command_fs_remove = 'fs.remove'

// command_fs_copy is the capability and IPC command name for copying a scoped file.
pub const command_fs_copy = 'fs.copy'

// command_fs_read_bytes is the capability and IPC command name for reading binary file bytes.
pub const command_fs_read_bytes = 'fs.read_bytes'

// command_fs_write_bytes is the capability and IPC command name for writing binary file bytes.
pub const command_fs_write_bytes = 'fs.write_bytes'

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

// command_storage_has is the capability and IPC command name for checking key existence.
pub const command_storage_has = 'storage.has'

// command_storage_list is the capability and IPC command name for listing stored keys.
pub const command_storage_list = 'storage.list'

// command_i18n_locale is the capability and IPC command name for locale information.
pub const command_i18n_locale = 'i18n.locale'

// command_http_get is the capability and IPC command name for an allowlisted HTTP GET.
pub const command_http_get = 'http.get'

// command_http_request is the capability and IPC command name for an allowlisted HTTP request.
pub const command_http_request = 'http.request'

// OsInfoPayload is the JSON-serializable response for `os.info`.
struct OsInfoPayload {
	os_name  string
	arch     string
	hostname string
	home_dir string
	temp_dir string
}

// LocalePayload is the JSON-serializable response for `i18n.locale`.
struct LocalePayload {
	locale   string
	language string
	region   string
	encoding string
	timezone string
}

// BinaryReadPayload is the JSON-serializable response for `fs.read_bytes`.
struct BinaryReadPayload {
	data_b64 string
	size     int
}

// BinaryWriteInput is the JSON-serializable input for `fs.write_bytes`.
struct BinaryWriteInput {
	path     string
	data_b64 string
}

// FsCopyInput is the JSON-serializable input for `fs.copy`.
struct FsCopyInput {
	src string
	dst string
}

// HttpRequestInput is the JSON-serializable input for `http.request`.
struct HttpRequestInput {
	method     string = 'GET'
	url        string
	headers    map[string]string
	body       string
	timeout_ms int
	max_bytes  int
}

// Adapters holds the plugin handles and the capability gate shared by
// every IPC handler. The logger is held by reference, so entries written
// through the adapter are visible in the caller's logger sink.
pub struct Adapters {
pub:
	// scoped is the scoped filesystem the fs commands are confined to.
	scoped fs.ScopedFs
	// store is the file-backed key-value store storage commands use.
	store storage.Store
	// http_client is the allowlisted HTTP client `http.*` uses. The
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
// an explicit HTTP `client` for `http.*` instead of the deny-all zero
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

// encode_os_info_json serializes an `osinfo.Info` struct into properly
// escaped JSON via `x.json2`.
pub fn encode_os_info_json(info osinfo.Info) string {
	return json2.encode(OsInfoPayload{
		os_name:  info.os_name
		arch:     info.arch
		hostname: info.hostname
		home_dir: info.home_dir
		temp_dir: info.temp_dir
	})
}

// encode_i18n_locale_json serializes an `i18n.Info` struct into
// properly escaped JSON via `x.json2`.
pub fn encode_i18n_locale_json(got i18n.Info) string {
	locale := got.locale
	return json2.encode(LocalePayload{
		locale:   locale.locale_name()
		language: locale.language
		region:   locale.region
		encoding: locale.encoding
		timezone: got.timezone
	})
}

// register registers every non-reserved plugin command on `router`.
pub fn (a Adapters) register(mut router ipc.Router) {
	register_fs(mut router, a)
	register_log(mut router, a)
	register_osinfo(mut router, a)
	register_storage(mut router, a)
	register_i18n(mut router, a)
	register_http(mut router, a)
}

// register_with_specs registers every non-reserved plugin command and its
// canonical `ipc.CommandSpec` descriptor on `router`.
pub fn (a Adapters) register_with_specs(mut router ipc.Router) ! {
	a.register(mut router)
	for spec in command_specs() {
		router.register_spec(spec)!
	}
}

// register_fs registers all `fs.*` commands on `router`.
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
	router.register(command_fs_stat, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_stat(msg)!
	})
	router.register(command_fs_mkdir, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_mkdir(msg)!
	})
	router.register(command_fs_remove, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_remove(msg)!
	})
	router.register(command_fs_copy, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_copy(msg)!
	})
	router.register(command_fs_read_bytes, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_read_bytes(msg)!
	})
	router.register(command_fs_write_bytes, fn [a] (msg ipc.Message) !string {
		return a.handle_fs_write_bytes(msg)!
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
// the result is the file contents.
pub fn (a Adapters) handle_fs_read(msg ipc.Message) !string {
	a.require_capability(command_fs_read)!
	return a.scoped.read(msg.payload.trim_space())!
}

// handle_fs_write handles `fs.write`: the payload is `<path>\n<content>`
// and the result is `ok`.
pub fn (a Adapters) handle_fs_write(msg ipc.Message) !string {
	a.require_capability(command_fs_write)!
	path, content := split_write_payload(msg.payload)!
	a.scoped.write(path, content)!
	return 'ok'
}

// handle_fs_list handles `fs.list`: the payload is the relative path (or
// empty for the root) and the result is the entry names joined by `\n`.
pub fn (a Adapters) handle_fs_list(msg ipc.Message) !string {
	a.require_capability(command_fs_list)!
	entries := a.scoped.list(msg.payload.trim_space())!
	return entries.join('\n')
}

// handle_fs_stat handles `fs.stat`: returns JSON-encoded `fs.FileStat`.
pub fn (a Adapters) handle_fs_stat(msg ipc.Message) !string {
	a.require_capability(command_fs_stat)!
	st := a.scoped.stat(msg.payload.trim_space())!
	return json2.encode(st)
}

// handle_fs_mkdir handles `fs.mkdir`: creates a scoped directory and returns `ok`.
pub fn (a Adapters) handle_fs_mkdir(msg ipc.Message) !string {
	a.require_capability(command_fs_mkdir)!
	a.scoped.mkdir(msg.payload.trim_space())!
	return 'ok'
}

// handle_fs_remove handles `fs.remove`: deletes a scoped file or empty dir.
pub fn (a Adapters) handle_fs_remove(msg ipc.Message) !string {
	a.require_capability(command_fs_remove)!
	a.scoped.remove(msg.payload.trim_space())!
	return 'ok'
}

// handle_fs_copy handles `fs.copy`: copies `<src>\n<dst>` or JSON
// `{"src":"...","dst":"..."}` inside the scope root and returns `ok`.
pub fn (a Adapters) handle_fs_copy(msg ipc.Message) !string {
	a.require_capability(command_fs_copy)!
	trimmed := msg.payload.trim_space()
	if trimmed.starts_with('{') {
		inp := json2.decode[FsCopyInput](trimmed) or {
			return error('vulpi.plugins.adapters: invalid fs.copy JSON: ${err.msg()}')
		}
		a.scoped.copy(inp.src, inp.dst)!
		return 'ok'
	}
	src, dst := split_write_payload(msg.payload)!
	a.scoped.copy(src, dst.trim_space())!
	return 'ok'
}

// handle_fs_read_bytes handles `fs.read_bytes`: returns JSON with base64 bytes.
pub fn (a Adapters) handle_fs_read_bytes(msg ipc.Message) !string {
	a.require_capability(command_fs_read_bytes)!
	data := a.scoped.read_bytes(msg.payload.trim_space())!
	return json2.encode(BinaryReadPayload{
		data_b64: base64.encode(data)
		size:     data.len
	})
}

// handle_fs_write_bytes handles `fs.write_bytes`: decodes JSON
// `{"path":"...","data_b64":"..."}` and writes raw bytes safely.
pub fn (a Adapters) handle_fs_write_bytes(msg ipc.Message) !string {
	a.require_capability(command_fs_write_bytes)!
	inp := json2.decode[BinaryWriteInput](msg.payload) or {
		return error('vulpi.plugins.adapters: invalid fs.write_bytes JSON: ${err.msg()}')
	}
	if inp.path.trim_space() == '' {
		return error('vulpi.plugins.adapters: fs.write_bytes path must not be empty')
	}
	raw := if inp.data_b64 == '' {
		[]u8{}
	} else {
		base64.decode_strict(inp.data_b64) or {
			return error('vulpi.plugins.adapters: invalid base64 in fs.write_bytes: ${err.msg()}')
		}
	}
	a.scoped.write_bytes(inp.path, raw)!
	return 'ok'
}

// handle_log_write handles `log.write`: the payload is the message with
// an optional level prefix, and the result is the rendered log line.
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

// handle_os_info handles `os.info`: returns properly JSON-escaped host
// information via `x.json2`.
pub fn (a Adapters) handle_os_info(_msg ipc.Message) !string {
	a.require_capability(command_os_info)!
	return encode_os_info_json(osinfo.info())
}

// register_storage registers `storage.*` commands on `router`.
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
	router.register(command_storage_has, fn [a] (msg ipc.Message) !string {
		return a.handle_storage_has(msg)!
	})
	router.register(command_storage_list, fn [a] (msg ipc.Message) !string {
		return a.handle_storage_list(msg)!
	})
}

// register_i18n registers `i18n.locale` on `router`.
pub fn register_i18n(mut router ipc.Router, a Adapters) {
	router.register(command_i18n_locale, fn [a] (msg ipc.Message) !string {
		return a.handle_i18n_locale(msg)!
	})
}

// handle_storage_get handles `storage.get`: the payload is the key and
// the result is the stored value.
pub fn (a Adapters) handle_storage_get(msg ipc.Message) !string {
	a.require_capability(command_storage_get)!
	return a.store.get(msg.payload.trim_space())!
}

// handle_storage_set handles `storage.set`: the payload is
// `<key>\n<value>` and the result is `ok`.
pub fn (a Adapters) handle_storage_set(msg ipc.Message) !string {
	a.require_capability(command_storage_set)!
	key, value := split_storage_payload(msg.payload)!
	a.store.set(key, value)!
	return 'ok'
}

// handle_storage_delete handles `storage.delete`: the payload is the
// key and the result is `ok`.
pub fn (a Adapters) handle_storage_delete(msg ipc.Message) !string {
	a.require_capability(command_storage_delete)!
	a.store.delete(msg.payload.trim_space())!
	return 'ok'
}

// handle_storage_has handles `storage.has`: validates the key and
// returns `'true'` or `'false'`.
pub fn (a Adapters) handle_storage_has(msg ipc.Message) !string {
	a.require_capability(command_storage_has)!
	key := msg.payload.trim_space()
	storage.validate_key(key)!
	return if a.store.has(key) { 'true' } else { 'false' }
}

// handle_storage_list handles `storage.list`: returns JSON-encoded list
// of stored keys.
pub fn (a Adapters) handle_storage_list(_msg ipc.Message) !string {
	a.require_capability(command_storage_list)!
	keys := a.store.list()!
	return json2.encode(keys)
}

// register_http registers `http.get` and `http.request` on `router`.
pub fn register_http(mut router ipc.Router, a Adapters) {
	router.register(command_http_get, fn [a] (msg ipc.Message) !string {
		return a.handle_http_get(msg)!
	})
	router.register(command_http_request, fn [a] (msg ipc.Message) !string {
		return a.handle_http_request(msg)!
	})
}

// handle_http_get handles `http.get`: the payload is the URL and the
// result is the fetched body.
pub fn (a Adapters) handle_http_get(msg ipc.Message) !string {
	a.require_capability(command_http_get)!
	return a.http_client.get(msg.payload.trim_space())!
}

// handle_http_request handles `http.request`: decodes JSON options and
// returns a JSON-serialized `http.HttpResponse`.
pub fn (a Adapters) handle_http_request(msg ipc.Message) !string {
	a.require_capability(command_http_request)!
	inp := json2.decode[HttpRequestInput](msg.payload) or {
		return error('vulpi.plugins.adapters: invalid http.request JSON: ${err.msg()}')
	}
	method := http.parse_method(if inp.method == '' { 'GET' } else { inp.method })!
	resp := a.http_client.request(http.RequestOptions{
		method:     method
		url:        inp.url
		headers:    inp.headers
		body:       inp.body
		timeout_ms: inp.timeout_ms
		max_bytes:  inp.max_bytes
	})!
	return json2.encode(resp)
}

// handle_i18n_locale handles `i18n.locale`: returns properly JSON-escaped
// locale and timezone information via `x.json2`.
pub fn (a Adapters) handle_i18n_locale(_msg ipc.Message) !string {
	a.require_capability(command_i18n_locale)!
	return encode_i18n_locale_json(i18n.info())
}

// command_specs returns canonical `ipc.CommandSpec` descriptors for
// every non-reserved core adapter command (`fs`, `storage`, `http`,
// `log`, `os`, `i18n`) for JSON Schema export and TypeScript codegen.
pub fn command_specs() []ipc.CommandSpec {
	return [
		ipc.CommandSpec{
			command:        command_fs_read
			description:    'Read a UTF-8 text file inside the scoped filesystem root.'
			capability:     command_fs_read
			payload_format: 'text'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:         command_fs_write
			description:     'Write a UTF-8 text file inside the scoped filesystem root.'
			capability:      command_fs_write
			payload_format:  'text'
			input_type_name: 'FsWriteInput'
			input_fields:    [
				ipc.FieldSpec{
					name:        'path'
					kind:        .string_type
					description: 'Relative destination path inside the scope root.'
				},
				ipc.FieldSpec{
					name:        'content'
					kind:        .string_type
					description: 'Text content to write.'
				},
			]
			output_kind:     .string_type
		},
		ipc.CommandSpec{
			command:        command_fs_list
			description:    'List entries inside a scoped directory.'
			capability:     command_fs_list
			payload_format: 'text'
			output_kind:    .array_type
		},
		ipc.CommandSpec{
			command:          command_fs_stat
			description:      'Return metadata for a scoped file or directory.'
			capability:       command_fs_stat
			payload_format:   'text'
			output_type_name: 'FsStat'
			output_fields:    [
				ipc.FieldSpec{ name: 'size', kind: .int_type },
				ipc.FieldSpec{ name: 'is_dir', kind: .bool_type },
				ipc.FieldSpec{ name: 'is_file', kind: .bool_type },
				ipc.FieldSpec{ name: 'is_link', kind: .bool_type },
				ipc.FieldSpec{ name: 'modified_at', kind: .int_type },
				ipc.FieldSpec{ name: 'mode', kind: .int_type },
			]
		},
		ipc.CommandSpec{
			command:        command_fs_mkdir
			description:    'Create a directory (and missing parents) inside the scope root.'
			capability:     command_fs_mkdir
			payload_format: 'text'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:        command_fs_remove
			description:    'Remove a file or empty directory inside the scope root.'
			capability:     command_fs_remove
			payload_format: 'text'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:         command_fs_copy
			description:     'Copy a regular file inside the scope root.'
			capability:      command_fs_copy
			payload_format:  'json'
			input_type_name: 'FsCopyInput'
			input_fields:    [
				ipc.FieldSpec{ name: 'src', kind: .string_type },
				ipc.FieldSpec{ name: 'dst', kind: .string_type },
			]
			output_kind:     .string_type
		},
		ipc.CommandSpec{
			command:          command_fs_read_bytes
			description:      'Read a binary file as base64 inside the scope root.'
			capability:       command_fs_read_bytes
			payload_format:   'text'
			output_type_name: 'FsReadBytesOutput'
			output_fields:    [
				ipc.FieldSpec{ name: 'data_b64', kind: .string_type },
				ipc.FieldSpec{ name: 'size', kind: .int_type },
			]
		},
		ipc.CommandSpec{
			command:         command_fs_write_bytes
			description:     'Write a base64-encoded binary file inside the scope root.'
			capability:      command_fs_write_bytes
			payload_format:  'json'
			input_type_name: 'FsWriteBytesInput'
			input_fields:    [
				ipc.FieldSpec{ name: 'path', kind: .string_type },
				ipc.FieldSpec{ name: 'data_b64', kind: .string_type },
			]
			output_kind:     .string_type
		},
		ipc.CommandSpec{
			command:        command_log_write
			description:    'Write a structured log entry with optional level prefix.'
			capability:     command_log_write
			payload_format: 'text'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:          command_os_info
			description:      'Query host OS, architecture, hostname, and standard directories.'
			capability:       command_os_info
			payload_format:   'empty'
			output_type_name: 'OsInfo'
			output_fields:    [
				ipc.FieldSpec{ name: 'os_name', kind: .string_type },
				ipc.FieldSpec{ name: 'arch', kind: .string_type },
				ipc.FieldSpec{ name: 'hostname', kind: .string_type },
				ipc.FieldSpec{ name: 'home_dir', kind: .string_type },
				ipc.FieldSpec{ name: 'temp_dir', kind: .string_type },
			]
		},
		ipc.CommandSpec{
			command:        command_storage_get
			description:    'Read a plain JSON KV entry by key.'
			capability:     command_storage_get
			payload_format: 'text'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:         command_storage_set
			description:     'Write a plain JSON KV entry by key.'
			capability:      command_storage_set
			payload_format:  'text'
			input_type_name: 'StorageSetInput'
			input_fields:    [
				ipc.FieldSpec{ name: 'key', kind: .string_type },
				ipc.FieldSpec{ name: 'value', kind: .string_type },
			]
			output_kind:     .string_type
		},
		ipc.CommandSpec{
			command:        command_storage_delete
			description:    'Delete a plain JSON KV entry by key.'
			capability:     command_storage_delete
			payload_format: 'text'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:        command_storage_has
			description:    'Check whether a plain JSON KV entry exists.'
			capability:     command_storage_has
			payload_format: 'text'
			output_kind:    .bool_type
		},
		ipc.CommandSpec{
			command:        command_storage_list
			description:    'List all stored KV keys.'
			capability:     command_storage_list
			payload_format: 'empty'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:          command_i18n_locale
			description:      'Detect host locale and timezone settings.'
			capability:       command_i18n_locale
			payload_format:   'empty'
			output_type_name: 'LocaleInfo'
			output_fields:    [
				ipc.FieldSpec{ name: 'locale', kind: .string_type },
				ipc.FieldSpec{ name: 'language', kind: .string_type },
				ipc.FieldSpec{ name: 'region', kind: .string_type },
				ipc.FieldSpec{ name: 'encoding', kind: .string_type },
				ipc.FieldSpec{ name: 'timezone', kind: .string_type },
			]
		},
		ipc.CommandSpec{
			command:        command_http_get
			description:    'Execute an allowlisted HTTP(S) GET request with streaming size limits.'
			capability:     command_http_get
			payload_format: 'text'
			output_kind:    .string_type
		},
		ipc.CommandSpec{
			command:          command_http_request
			description:      'Execute an allowlisted HTTP(S) request supporting methods, headers, timeouts, and size caps.'
			capability:       command_http_request
			payload_format:   'json'
			input_type_name:  'HttpRequestInput'
			input_fields:     [
				ipc.FieldSpec{ name: 'method', kind: .string_type },
				ipc.FieldSpec{ name: 'url', kind: .string_type },
				ipc.FieldSpec{ name: 'headers', kind: .object_type, required: false },
				ipc.FieldSpec{ name: 'body', kind: .string_type, required: false },
				ipc.FieldSpec{ name: 'timeout_ms', kind: .int_type, required: false },
				ipc.FieldSpec{ name: 'max_bytes', kind: .int_type, required: false },
			]
			output_type_name: 'HttpResponse'
			output_fields:    [
				ipc.FieldSpec{ name: 'status_code', kind: .int_type },
				ipc.FieldSpec{ name: 'headers', kind: .object_type },
				ipc.FieldSpec{ name: 'body', kind: .string_type },
			]
		},
	]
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
