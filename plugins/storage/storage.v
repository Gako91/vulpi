// Module vulpi.plugins.storage provides a file-backed key-value store
// for Vulpi plugins. Naming: this directory is `vulpi/plugins/storage/`,
// so following the sibling rule (`vulpi/plugins` is `vulpi.plugins`),
// the manifest name and import path are `vulpi.plugins.storage`; the V
// module declaration is the last segment, `storage`. Every entry is one
// JSON file inside a single root directory, confined with the same
// approach as `vulpi.plugins.fs`: keys are validated as a single safe
// file-name segment (no separators, no `..`, no absolute form), and
// the backing scoped filesystem cleans the resulting relative path
// again and applies resolved-path containment before any I/O, so a
// key whose entry file (or the root entry path) is a symlink pointing
// outside the root is rejected for get, set, and delete. The fs
// plugin's TOCTOU limit applies here too: the containment check and
// the open are not atomic, so no atomicity is claimed.
// Each file holds exactly one JSON string (the value, escaped), so a
// store survives process restarts without any extra index file.
module storage

import os
import vulpi.plugins.fs

// file_suffix is the suffix appended to every key to form its file name.
const file_suffix = '.json'

// Store is a file-backed key-value store confined to a root directory.
// One JSON file per key lives directly inside `root`.
pub struct Store {
pub:
	// scoped is the scoped filesystem every entry file is confined to.
	scoped fs.ScopedFs
	// root is the root directory every entry is confined to.
	root string
}

// new_store returns a Store confined to `root`.
// It returns an error when `root` is empty. The root does not need to
// exist yet; `set` creates it.
pub fn new_store(root string) !Store {
	scoped := fs.new_scoped_fs(root)!
	return Store{
		scoped: scoped
		root:   scoped.root
	}
}

// validate_key returns an error unless `key` is a single safe segment:
// non-empty, not `.` or `..`, with no path separator, drive colon, or
// `..` substring, and only ASCII letters, digits, `-`, `_`, or `.`.
pub fn validate_key(key string) ! {
	trimmed := key.trim_space()
	if trimmed == '' {
		return error('vulpi.plugins.storage: key must not be empty')
	}
	if trimmed != key {
		return error('vulpi.plugins.storage: key must not have surrounding whitespace: "${key}"')
	}
	if key.contains('/') || key.contains('\\') || key.contains(':') {
		return error('vulpi.plugins.storage: key must not contain a path separator: "${key}"')
	}
	if key == '.' || key.contains('..') {
		return error('vulpi.plugins.storage: path traversal denied in key: "${key}"')
	}
	for ch in key {
		is_digit := ch >= `0` && ch <= `9`
		is_lower := ch >= `a` && ch <= `z`
		is_upper := ch >= `A` && ch <= `Z`
		if !is_digit && !is_lower && !is_upper && ch != `-` && ch != `_` && ch != `.` {
			return error('vulpi.plugins.storage: key contains an unsafe character: "${key}"')
		}
	}
}

// file_name returns the entry file name for a validated `key`.
pub fn file_name(key string) !string {
	validate_key(key)!
	return '${key}${file_suffix}'
}

// get returns the value stored under `key`.
// It returns an error when the key is invalid or no entry exists, or
// when the entry file does not hold one JSON string.
pub fn (s Store) get(key string) !string {
	name := file_name(key)!
	if !s.scoped.exists(name) {
		return error('vulpi.plugins.storage: key not found: "${key}"')
	}
	return decode_json_string(s.scoped.read(name)!)!
}

// set stores `value` under `key`, replacing any previous value, and
// persists it as one JSON string in the key file inside the root.
// It returns an error when the key is invalid or the write fails.
pub fn (s Store) set(key string, value string) ! {
	s.scoped.write(file_name(key)!, encode_json_string(value))!
}

// delete removes the entry stored under `key` via descriptor-relative
// removal. It returns an error when the key is invalid or no entry
// exists.
pub fn (s Store) delete(key string) ! {
	name := file_name(key)!
	if !s.scoped.exists(name) {
		return error('vulpi.plugins.storage: key not found: "${key}"')
	}
	s.scoped.remove(name)!
}

// has reports whether an entry exists under `key`.
// An invalid key never exists for this store.
pub fn (s Store) has(key string) bool {
	name := file_name(key) or { return false }
	return s.scoped.exists(name)
}

// list returns the sorted keys that currently have an entry.
// Files in the root without the entry suffix are ignored.
pub fn (s Store) list() ![]string {
	if !os.exists(s.root) {
		return []string{}
	}
	mut keys := []string{}
	for entry in s.scoped.list('')! {
		// `exists` applies resolved-path containment, so an entry that
		// is a symlink pointing outside the root is never listed.
		if entry.ends_with(file_suffix) && entry.len > file_suffix.len && s.scoped.exists(entry) {
			keys << entry[..entry.len - file_suffix.len]
		}
	}
	keys.sort()
	return keys
}

// encode_json_string returns `value` as one JSON string literal, with
// quotes, backslashes, and control characters escaped.
pub fn encode_json_string(value string) string {
	mut out := '"'
	for ch in value {
		match ch {
			`"` { out += '\\"' }
			`\\` { out += '\\\\' }
			`\n` { out += '\\n' }
			`\r` { out += '\\r' }
			`\t` { out += '\\t' }
			else {
				if ch < 0x20 {
					out += '\\u${ch:04x}'
				} else {
					out += ch.ascii_str()
				}
			}
		}
	}
	out += '"'
	return out
}

// decode_json_string returns the string held in one JSON string literal.
// It returns an error when `text` is not exactly one quoted JSON string
// or contains an unsupported escape.
pub fn decode_json_string(text string) !string {
	trimmed := text.trim_space()
	if trimmed.len < 2 || !trimmed.starts_with('"') || !trimmed.ends_with('"') {
		return error('vulpi.plugins.storage: entry is not a JSON string')
	}
	body := trimmed[1..trimmed.len - 1]
	mut out := ''
	mut i := 0
	for i < body.len {
		ch := body[i]
		if ch != `\\` {
			out += ch.ascii_str()
			i++
			continue
		}
		if i + 1 >= body.len {
			return error('vulpi.plugins.storage: entry has a trailing escape')
		}
		esc := body[i + 1]
		match esc {
			`"` { out += '"' }
			`\\` { out += '\\' }
			`/` { out += '/' }
			`n` { out += '\n' }
			`r` { out += '\r' }
			`t` { out += '\t' }
			`b` { out += '\x08' }
			`f` { out += '\x0c' }
			`u` {
				if i + 5 >= body.len {
					return error('vulpi.plugins.storage: entry has a short unicode escape')
				}
				hex := body[i + 2..i + 6]
				code := parse_hex(hex) or {
					return error('vulpi.plugins.storage: entry has a bad unicode escape')
				}
				if code < 0x80 {
					out += u8(code).ascii_str()
				} else {
					// Non-ASCII escapes were never produced by the
					// encoder (it writes UTF-8 bytes verbatim); keep
					// the raw escape instead of inventing a decoding.
					out += '\\u${hex}'
				}
				i += 4
			}
			else {
				return error('vulpi.plugins.storage: entry has an unsupported escape')
			}
		}
		i += 2
	}
	return out
}

// parse_hex returns the value of a non-empty hexadecimal string.
// It returns an error for any non-hex character.
fn parse_hex(value string) !int {
	if value == '' {
		return error('empty hex')
	}
	mut result := 0
	for ch in value {
		result *= 16
		if ch >= `0` && ch <= `9` {
			result += int(ch - `0`)
		} else if ch >= `a` && ch <= `f` {
			result += int(ch - `a`) + 10
		} else if ch >= `A` && ch <= `F` {
			result += int(ch - `A`) + 10
		} else {
			return error('bad hex digit')
		}
	}
	return result
}
