// Module vulpi.plugins.fs provides scoped filesystem access for Vulpi
// plugins. Naming: this directory is `vulpi/plugins/fs/`, so following
// the sibling rule (`vulpi/plugins` is `vulpi.plugins`, and each
// `vulpi/<name>` is `vulpi.<name>`), the manifest name and import path
// are `vulpi.plugins.fs`; the V module declaration is the last segment,
// `fs`. Every operation is confined to one root directory: relative
// paths are cleaned with pure string logic (re-implemented here, with
// no cross-module import) and any `..` segment or absolute path is
// denied, so traversal can never escape the root. Note that cleaning
// is lexical: a symlink inside the root that points outside it is not
// resolved or checked by this module.
module fs

import os

// ScopedFs is a filesystem handle confined to a single root directory.
// All paths passed to its methods are relative to `root`.
pub struct ScopedFs {
pub:
	// root is the absolute or relative directory every operation is
	// confined to. It is stored without a trailing separator.
	root string
}

// new_scoped_fs returns a ScopedFs confined to `root`.
// It returns an error when `root` is empty. The root does not need to
// exist yet; `write` creates missing directories inside it.
pub fn new_scoped_fs(root string) !ScopedFs {
	trimmed := root.trim_space()
	if trimmed == '' {
		return error('vulpi.plugins.fs: root must not be empty')
	}
	return ScopedFs{
		root: trimmed.trim_right('/\\')
	}
}

// clean_relative returns `path` with empty and `.` segments removed
// and separators normalised to `/`, using pure string logic. It
// returns an error for absolute paths and for any `..` segment, so a
// cleaned path can never escape the scope root.
pub fn clean_relative(path string) !string {
	normalised := path.replace('\\', '/')
	if normalised.starts_with('/') {
		return error('vulpi.plugins.fs: absolute path denied: "${path}"')
	}
	if normalised.len >= 2 && normalised[1] == `:` {
		return error('vulpi.plugins.fs: absolute path denied: "${path}"')
	}
	mut parts := []string{}
	for part in normalised.split('/') {
		if part == '' || part == '.' {
			continue
		}
		if part == '..' {
			return error('vulpi.plugins.fs: path traversal denied: .. segment in "${path}"')
		}
		parts << part
	}
	return parts.join('/')
}

// resolve returns the on-disk path for the relative `path` inside the
// root. An empty (or `.`) path resolves to the root itself. It returns
// an error when `path` would escape the root.
pub fn (s ScopedFs) resolve(path string) !string {
	cleaned := clean_relative(path)!
	if cleaned == '' {
		return s.root
	}
	return '${s.root}/${cleaned}'
}

// read returns the contents of the file at the relative `path`.
// It returns an error when the path escapes the root or the file
// cannot be read.
pub fn (s ScopedFs) read(path string) !string {
	return os.read_file(s.resolve(path)!)!
}

// write writes `content` to the file at the relative `path`, creating
// missing parent directories inside the root. It returns an error
// when the path escapes the root or the write fails.
pub fn (s ScopedFs) write(path string, content string) ! {
	resolved := s.resolve(path)!
	parent := os.dir(resolved)
	if parent != '' && parent != resolved {
		os.mkdir_all(parent)!
	}
	os.write_file(resolved, content)!
}

// list returns the sorted entry names inside the directory at the
// relative `path`. An empty path lists the root itself. It returns an
// error when the path escapes the root or cannot be listed.
pub fn (s ScopedFs) list(path string) ![]string {
	mut entries := os.ls(s.resolve(path)!)!
	entries.sort()
	return entries
}

// exists reports whether the relative `path` exists inside the root.
// A path that escapes the root never exists for this handle.
pub fn (s ScopedFs) exists(path string) bool {
	resolved := s.resolve(path) or { return false }
	return os.exists(resolved)
}
