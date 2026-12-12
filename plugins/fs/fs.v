// Module vulpi.plugins.fs provides scoped filesystem access for Vulpi
// plugins. Naming: this directory is `vulpi/plugins/fs/`, so following
// the sibling rule (`vulpi/plugins` is `vulpi.plugins`, and each
// `vulpi/<name>` is `vulpi.<name>`), the manifest name and import path
// are `vulpi.plugins.fs`; the V module declaration is the last segment,
// `fs`. Every operation is confined to one root directory: relative
// paths are cleaned with pure string logic (re-implemented here, with
// no cross-module import) and any `..` segment or absolute path is
// denied, so lexical traversal can never escape the root. Cleaning is
// then backed by resolved-path containment: the target (or, for a
// not-yet-created file, its deepest existing ancestor) is resolved
// with `os.real_path` and must stay inside the resolved root, so a
// symlink inside the root that points outside it is rejected for
// read, write, and list. Remaining limit, stated honestly: this is a
// check-then-open defence and is not atomic. A local attacker who can
// concurrently rewrite entries inside the root could swap a checked
// path for a symlink between the check and the open (a TOCTOU race);
// closing that race needs descriptor-relative opens (for example
// `openat2` with `RESOLVE_BENEATH`), which V's `os` module does not
// expose, so no atomicity is claimed here.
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

// normalised_for_compare returns `path` with separators normalised
// to `/` and no trailing separator, for containment comparison.
fn normalised_for_compare(path string) string {
	normalised := path.replace('\\', '/')
	if normalised.len > 1 {
		return normalised.trim_right('/')
	}
	return normalised
}

// resolved_existing returns `path` with its deepest existing prefix
// (a dangling symlink counts as existing) resolved via `os.real_path`
// and any not-yet-created tail segments appended unchanged.
fn resolved_existing(path string) string {
	mut cur := os.abs_path(path)
	mut tail := []string{}
	for cur != '' && !os.exists(cur) && !os.is_link(cur) {
		name := os.file_name(cur)
		if name == '' || name == '.' {
			break
		}
		tail.insert(0, name)
		parent := os.dir(cur)
		if parent == cur {
			break
		}
		cur = parent
	}
	mut resolved := normalised_for_compare(os.real_path(cur))
	if resolved == '' {
		resolved = '/'
	}
	for segment in tail {
		if resolved == '/' {
			resolved = '/${segment}'
		} else {
			resolved = '${resolved}/${segment}'
		}
	}
	return resolved
}

// is_inside reports whether resolved `candidate` is `root` or under it.
// Both paths must already be normalised for comparison.
fn is_inside(candidate string, root string) bool {
	if root == '/' {
		return candidate.starts_with('/')
	}
	return candidate == root || candidate.starts_with('${root}/')
}

// check_contained returns an error when the on-disk path `lexical`
// resolves outside the resolved root. The deepest existing ancestor
// is resolved, so escapes through symlinked parents of files that do
// not exist yet are rejected too.
fn (s ScopedFs) check_contained(lexical string, path string) ! {
	resolved_root := resolved_existing(s.root)
	resolved := resolved_existing(lexical)
	if !is_inside(resolved, resolved_root) {
		return error('vulpi.plugins.fs: symlink escape denied: "${path}" resolves outside the root')
	}
}

// resolve returns the on-disk path for the relative `path` inside the
// root. An empty (or `.`) path resolves to the root itself. It returns
// an error when `path` would escape the root lexically or, once
// symlinks in its existing prefix are resolved, on disk.
pub fn (s ScopedFs) resolve(path string) !string {
	cleaned := clean_relative(path)!
	lexical := if cleaned == '' { s.root } else { '${s.root}/${cleaned}' }
	s.check_contained(lexical, path)!
	return lexical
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
	// Re-resolve after creating parents so a parent that appeared as a
	// symlink during creation is rejected before any bytes are written.
	// This narrows but does not close the TOCTOU race noted above.
	s.resolve(path)!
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
