// Module vulpi.plugins.log provides leveled, structured logging for
// Vulpi plugins. Naming: this directory is `vulpi/plugins/log/`, so
// following the sibling rule (`vulpi/plugins` is `vulpi.plugins`), the
// manifest name and import path are `vulpi.plugins.log`; the V module
// declaration is the last segment, `log`.
//
// Each entry is rendered as one structured line
// (`level=<level> message="<message>" k=v ...`), automatically runs
// through a secret/token redaction filter (unless explicitly disabled),
// and can emit to the in-memory sink, stdout, and a bounded rotating
// file sink.
module log

import os
import strings
import sync

// redacted_marker is the replacement text inserted for sensitive values.
pub const redacted_marker = '[REDACTED]'

// default_max_file_bytes is the default size threshold per log file: 1 MiB.
pub const default_max_file_bytes = i64(1024 * 1024)

// default_max_rotated_files is the default number of rotated backups kept.
pub const default_max_rotated_files = 3

// max_log_path_bytes bounds configured log file paths.
pub const max_log_path_bytes = 4096

// Level is the severity of a log entry, in increasing order.
pub enum Level {
	debug
	info
	warn
	error
}

// level_name returns the stable lowercase name of `level`, as used in
// the structured line format.
pub fn level_name(level Level) string {
	return match level {
		.debug { 'debug' }
		.info { 'info' }
		.warn { 'warn' }
		.error { 'error' }
	}
}

// Field is a single structured key/value pair attached to an entry.
// Keys and values are rendered verbatim, except that spaces, quotes,
// and newlines are replaced by `_` so a field can never break the
// one-line format.
pub struct Field {
pub:
	// key is the field name.
	key string
	// value is the field value.
	value string
}

// Entry is a single log record before rendering.
pub struct Entry {
pub:
	// level is the severity of the entry.
	level Level
	// message is the human-readable message.
	message string
	// fields holds the structured key/value pairs of the entry.
	fields []Field
}

// FileSinkConfig configures a bounded rotating file sink.
pub struct FileSinkConfig {
pub:
	// path is the destination log file path. Empty disables file logging.
	path string
	// max_bytes is the maximum size of the active log file before rotation.
	max_bytes i64 = default_max_file_bytes
	// max_files is the maximum number of rotated backup files to retain.
	max_files int = default_max_rotated_files
}

// LoggerConfig configures sinks and redaction on a `Logger`.
pub struct LoggerConfig {
pub:
	// min_level is the lowest severity accepted by the logger.
	min_level Level = .info
	// to_stdout writes every accepted log line to standard output.
	to_stdout bool
	// disable_redaction disables automatic secret redaction when true.
	disable_redaction bool
	// file_sink optionally enables bounded rotating file output.
	file_sink FileSinkConfig
}

// validate_file_sink_config validates `cfg`, rejecting null bytes, `..`
// traversal segments, unbounded path lengths, and invalid rotation bounds.
pub fn validate_file_sink_config(cfg FileSinkConfig) ! {
	if cfg.path.trim_space() == '' {
		return error('vulpi.plugins.log: file sink path must not be empty')
	}
	if cfg.path.len > max_log_path_bytes {
		return error('vulpi.plugins.log: file sink path exceeds ${max_log_path_bytes} bytes')
	}
	if cfg.path.contains('\0') {
		return error('vulpi.plugins.log: file sink path contains a null byte')
	}
	norm := cfg.path.replace('\\', '/')
	for seg in norm.split('/') {
		if seg == '..' {
			return error('vulpi.plugins.log: file sink path traversal denied')
		}
	}
	if cfg.max_bytes <= 0 {
		return error('vulpi.plugins.log: file sink max_bytes must be positive')
	}
	if cfg.max_files < 1 || cfg.max_files > 100 {
		return error('vulpi.plugins.log: file sink max_files must be between 1 and 100')
	}
}

// Logger is a leveled logger with an in-memory sink, optional stdout sink,
// optional rotating file sink, and automatic secret redaction.
pub struct Logger {
pub:
	// min_level is the lowest severity the logger accepts.
	min_level Level
pub mut:
	// to_stdout enables printing formatted lines to stdout.
	to_stdout bool
	// disable_redaction disables secret/token filtering when true.
	disable_redaction bool
	// file_sink holds the rotating file sink configuration when active.
	file_sink FileSinkConfig
	// lines holds every accepted entry in structured line format, in
	// the order the entries were logged.
	lines []string
mut:
	mu sync.Mutex
}

// new_logger returns a Logger that accepts entries at or above
// `min_level` and stores them in its in-memory sink with redaction active.
pub fn new_logger(min_level Level) Logger {
	return Logger{
		min_level: min_level
	}
}

// new_logger_with_config returns a validated Logger configured with
// stdout, rotating file sink, and secret redaction options.
pub fn new_logger_with_config(cfg LoggerConfig) !Logger {
	if cfg.file_sink.path != '' {
		validate_file_sink_config(cfg.file_sink)!
	}
	return Logger{
		min_level:         cfg.min_level
		to_stdout:         cfg.to_stdout
		disable_redaction: cfg.disable_redaction
		file_sink:         cfg.file_sink
	}
}

// set_stdout enables or disables writing accepted entries to stdout.
pub fn (mut l Logger) set_stdout(enabled bool) {
	l.mu.lock()
	defer { l.mu.unlock() }
	l.to_stdout = enabled
}

// set_file_sink validates and configures a rotating file sink.
pub fn (mut l Logger) set_file_sink(cfg FileSinkConfig) ! {
	validate_file_sink_config(cfg)!
	l.mu.lock()
	defer { l.mu.unlock() }
	l.file_sink = cfg
}

// is_sensitive_key reports whether a structured field key is sensitive.
pub fn is_sensitive_key(key string) bool {
	lower := key.trim_space().to_lower()
	return lower in [
		'authorization',
		'password',
		'passwd',
		'pwd',
		'secret',
		'client_secret',
		'token',
		'access_token',
		'refresh_token',
		'id_token',
		'auth_token',
		'session_token',
		'api_key',
		'apikey',
		'private_key',
	]
}

// redact_secrets replaces Bearer/Authorization headers, `token=`/`password=`/
// `secret=`/`api_key=` parameters, and common API key prefixes with `[REDACTED]`.
pub fn redact_secrets(input string) string {
	if input == '' {
		return ''
	}
	mut out := input
	out = redact_kv_secrets(out)
	out = redact_bearer_tokens(out)
	out = redact_prefixed_tokens(out)
	return out
}

// redact_entry returns a copy of `entry` with message and fields redacted.
pub fn redact_entry(entry Entry) Entry {
	mut safe_fields := []Field{cap: entry.fields.len}
	for field in entry.fields {
		safe_val := if is_sensitive_key(field.key) {
			redacted_marker
		} else {
			redact_secrets(field.value)
		}
		safe_fields << Field{
			key:   field.key
			value: safe_val
		}
	}
	return Entry{
		level:   entry.level
		message: redact_secrets(entry.message)
		fields:  safe_fields
	}
}

// format_entry renders `entry` as one structured line:
// `level=<level> message="<message>"`, followed by ` <key>=<value>`
// for each field in order. Quotes and newlines in the message are
// replaced by `'` and a space so the entry stays on one line.
pub fn format_entry(entry Entry) string {
	safe_message := entry.message.replace('"', "'").replace('\n', ' ')
	mut line := strings.new_builder(128)
	line.write_string('level=')
	line.write_string(level_name(entry.level))
	line.write_string(' message="')
	line.write_string(safe_message)
	line.write_u8(`"`)
	for field in entry.fields {
		line.write_u8(` `)
		line.write_string(sanitize(field.key))
		line.write_u8(`=`)
		line.write_string(sanitize(field.value))
	}
	return line.str()
}

// log records `entry` when its level is at or above the logger
// minimum, applies redaction unless disabled, and writes to active sinks.
pub fn (mut l Logger) log(entry Entry) bool {
	if int(entry.level) < int(l.min_level) {
		return false
	}
	effective := if l.disable_redaction { entry } else { redact_entry(entry) }
	line := format_entry(effective)
	l.mu.lock()
	l.lines << line
	to_stdout := l.to_stdout
	sink := l.file_sink
	l.mu.unlock()
	if to_stdout {
		println(line)
	}
	if sink.path != '' {
		write_rotating_line(sink, line) or {}
	}
	return true
}

// debug logs `message` with `fields` at the debug level and reports
// whether the entry was accepted.
pub fn (mut l Logger) debug(message string, fields []Field) bool {
	return l.log(Entry{ level: .debug, message: message, fields: fields })
}

// info logs `message` with `fields` at the info level and reports
// whether the entry was accepted.
pub fn (mut l Logger) info(message string, fields []Field) bool {
	return l.log(Entry{ level: .info, message: message, fields: fields })
}

// warn logs `message` with `fields` at the warn level and reports
// whether the entry was accepted.
pub fn (mut l Logger) warn(message string, fields []Field) bool {
	return l.log(Entry{ level: .warn, message: message, fields: fields })
}

// error logs `message` with `fields` at the error level and reports
// whether the entry was accepted.
pub fn (mut l Logger) error(message string, fields []Field) bool {
	return l.log(Entry{ level: .error, message: message, fields: fields })
}

// len returns the number of entries held in the in-memory sink.
pub fn (l Logger) len() int {
	return l.lines.len
}

// clear removes every entry from the in-memory sink.
pub fn (mut l Logger) clear() {
	l.mu.lock()
	defer { l.mu.unlock() }
	l.lines.clear()
}

// write_rotating_line appends `line` to `cfg.path`, rotating backups when
// adding the line would exceed `cfg.max_bytes`.
fn write_rotating_line(cfg FileSinkConfig, line string) ! {
	validate_file_sink_config(cfg)!
	parent := os.dir(cfg.path)
	if parent != '' && parent != '.' && !os.is_dir(parent) {
		os.mkdir_all(parent)!
	}
	payload := line + '\n'
	if os.exists(cfg.path) {
		cur_size := i64(os.file_size(cfg.path))
		if cur_size + i64(payload.len) > cfg.max_bytes {
			rotate_files(cfg.path, cfg.max_files)
		}
	}
	mut f := os.open_append(cfg.path)!
	defer { f.close() }
	f.write_string(payload)!
}

// rotate_files shifts existing backups (`path.N` -> `path.(N+1)`) and
// moves the active `path` to `path.1`.
fn rotate_files(path string, max_files int) {
	oldest := '${path}.${max_files}'
	if os.exists(oldest) {
		os.rm(oldest) or {}
	}
	for i := max_files - 1; i >= 1; i-- {
		src := '${path}.${i}'
		dst := '${path}.${i + 1}'
		if os.exists(src) {
			os.mv(src, dst) or {}
		}
	}
	if os.exists(path) {
		os.mv(path, '${path}.1') or {}
	}
}

// sanitize replaces characters that would break the one-line format.
fn sanitize(value string) string {
	return value.replace(' ', '_').replace('"', '_').replace('\n', '_')
}

// is_token_char reports whether `ch` can be part of an unquoted token.
fn is_token_char(ch u8) bool {
	return (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`) || (ch >= `0` && ch <= `9`)
		|| ch == `-` || ch == `_` || ch == `.` || ch == `+` || ch == `/` || ch == `=`
		|| ch == `:`
}

// is_word_boundary reports whether `ch` is a safe boundary before a key/prefix.
fn is_word_boundary(ch u8) bool {
	return ch == ` ` || ch == `\t` || ch == `\n` || ch == `\r` || ch == `&` || ch == `?`
		|| ch == `;` || ch == `,` || ch == `"` || ch == `'` || ch == `(` || ch == `[`
		|| ch == `{` || ch == `=` || ch == `:`
}

// scan_value_end returns the exclusive end index of a possibly quoted secret value.
fn scan_value_end(s string, start int) int {
	if start >= s.len {
		return start
	}
	if s[start] == `"` || s[start] == `'` {
		quote := s[start]
		mut i := start + 1
		for i < s.len && s[i] != quote {
			i++
		}
		if i < s.len {
			return i + 1
		}
		return i
	}
	mut i := start
	for i < s.len {
		ch := s[i]
		if ch == ` ` || ch == `\t` || ch == `\n` || ch == `\r` || ch == `&` || ch == `;`
			|| ch == `,` || ch == `"` || ch == `'` || ch == `)` || ch == `]` || ch == `}` {
			break
		}
		i++
	}
	return i
}

// redact_bearer_tokens redacts standalone `Bearer <token>` sequences.
fn redact_bearer_tokens(input string) string {
	lower := input.to_lower()
	mut b := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		if i + 7 <= input.len && lower[i..].starts_with('bearer ')
			&& (i == 0 || is_word_boundary(input[i - 1])) {
			mut v_start := i + 7
			for v_start < input.len && input[v_start] == ` ` {
				v_start++
			}
			if v_start < input.len {
				if input[v_start..].starts_with(redacted_marker) {
					b.write_string(input[i..v_start + redacted_marker.len])
					i = v_start + redacted_marker.len
					continue
				}
				v_end := scan_value_end(input, v_start)
				b.write_string(input[i..v_start])
				b.write_string(redacted_marker)
				i = v_end
				continue
			}
		}
		b.write_u8(input[i])
		i++
	}
	return b.str()
}

// redact_kv_secrets redacts `token=`, `password=`, `secret=`, `api_key=`, etc.
fn redact_kv_secrets(input string) string {
	keys := [
		'access_token',
		'refresh_token',
		'id_token',
		'auth_token',
		'session_token',
		'client_secret',
		'private_key',
		'authorization',
		'password',
		'passwd',
		'api_key',
		'apikey',
		'secret',
		'token',
		'pwd',
	]
	lower := input.to_lower()
	mut b := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		if i == 0 || is_word_boundary(input[i - 1]) {
			mut matched := false
			for key in keys {
				if lower[i..].starts_with(key) {
					sep_idx := i + key.len
					if sep_idx < input.len && (input[sep_idx] == `=` || input[sep_idx] == `:`) {
						mut v_start := sep_idx + 1
						for v_start < input.len && input[v_start] == ` ` {
							v_start++
						}
						if key == 'authorization' {
							for scheme in ['bearer ', 'basic ', 'token '] {
								if v_start + scheme.len <= input.len
									&& lower[v_start..].starts_with(scheme) {
									v_start += scheme.len
									for v_start < input.len && input[v_start] == ` ` {
										v_start++
									}
									break
								}
							}
						}
						if v_start < input.len && input[v_start..].starts_with(redacted_marker) {
							b.write_string(input[i..v_start + redacted_marker.len])
							i = v_start + redacted_marker.len
							matched = true
							break
						}
						v_end := scan_value_end(input, v_start)
						if v_end > v_start {
							b.write_string(input[i..v_start])
							b.write_string(redacted_marker)
							i = v_end
							matched = true
							break
						}
					}
				}
			}
			if matched {
				continue
			}
		}
		b.write_u8(input[i])
		i++
	}
	return b.str()
}

// redact_prefixed_tokens redacts common API key prefixes (`sk-`, `ghp_`, `AKIA`, etc.).
fn redact_prefixed_tokens(input string) string {
	prefixes := [
		'github_pat_',
		'sk_live_',
		'sk_test_',
		'pk_live_',
		'xoxb-',
		'xoxp-',
		'ghp_',
		'gho_',
		'ghu_',
		'ghs_',
		'ghr_',
		'AKIA',
		'ASIA',
		'sk-',
	]
	mut b := strings.new_builder(input.len)
	mut i := 0
	for i < input.len {
		if i == 0 || is_word_boundary(input[i - 1]) {
			mut matched := false
			for prefix in prefixes {
				if input[i..].starts_with(prefix) {
					mut end := i + prefix.len
					for end < input.len && is_token_char(input[end]) {
						end++
					}
					if end - (i + prefix.len) >= 8 {
						b.write_string(redacted_marker)
						i = end
						matched = true
						break
					}
				}
			}
			if matched {
				continue
			}
		}
		b.write_u8(input[i])
		i++
	}
	return b.str()
}
