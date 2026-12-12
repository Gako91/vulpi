// Module vulpi.plugins.log provides leveled, structured logging for
// Vulpi plugins. Naming: this directory is `vulpi/plugins/log/`, so
// following the sibling rule (`vulpi/plugins` is `vulpi.plugins`), the
// manifest name and import path are `vulpi.plugins.log`; the V module
// declaration is the last segment, `log`. Each entry is rendered as
// one structured line (`level=<level> message="<message>" k=v ...`)
// and kept in an in-memory sink, so hosts and tests can inspect exactly
// what was logged without any I/O.
module log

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

// Logger is a leveled logger with an in-memory sink. Entries below
// `min_level` are dropped; accepted entries are appended, rendered,
// to `lines`.
pub struct Logger {
pub:
	// min_level is the lowest severity the logger accepts.
	min_level Level
pub mut:
	// lines holds every accepted entry in structured line format, in
	// the order the entries were logged.
	lines []string
}

// new_logger returns a Logger that accepts entries at or above
// `min_level` and stores them in its in-memory sink.
pub fn new_logger(min_level Level) Logger {
	return Logger{
		min_level: min_level
	}
}

// format_entry renders `entry` as one structured line:
// `level=<level> message="<message>"`, followed by ` <key>=<value>`
// for each field in order. Quotes and newlines in the message are
// replaced by `'` and a space so the entry stays on one line.
pub fn format_entry(entry Entry) string {
	safe_message := entry.message.replace('"', "'").replace('\n', ' ')
	mut line := 'level=${level_name(entry.level)} message="${safe_message}"'
	for field in entry.fields {
		line += ' ${sanitize(field.key)}=${sanitize(field.value)}'
	}
	return line
}

// log records `entry` when its level is at or above the logger
// minimum, and reports whether the entry was accepted.
pub fn (mut l Logger) log(entry Entry) bool {
	if int(entry.level) < int(l.min_level) {
		return false
	}
	l.lines << format_entry(entry)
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
	l.lines.clear()
}

// sanitize replaces characters that would break the one-line format.
fn sanitize(value string) string {
	return value.replace(' ', '_').replace('"', '_').replace('\n', '_')
}
