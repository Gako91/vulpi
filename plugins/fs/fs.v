// Module vulpi.plugins.fs provides scoped filesystem access for Vulpi
// plugins. Naming: this directory is `vulpi/plugins/fs/`, so following
// the sibling rule (`vulpi/plugins` is `vulpi.plugins`), the manifest
// name and import path are `vulpi.plugins.fs`; the V module
// declaration is the last segment, `fs`.
//
// Every operation is confined to one root directory: relative paths
// are cleaned with pure string logic (no cross-module import) and any
// `..` segment, null byte, or absolute path is denied. On POSIX
// systems (`_nix.c.v`), `read`, `read_bytes`, `write`, `write_bytes`,
// `list`, `exists`, `stat`, `mkdir`, `remove`, and `copy` traverse
// components descriptor-by-descriptor using `openat` + `O_NOFOLLOW` +
// `readlinkat` from an open root directory descriptor, closing the
// check-then-open symlink TOCTOU race while still permitting symlinks
// that remain inside the root.
module fs

import os

// FileStat describes metadata for an entry inside a `ScopedFs`.
pub struct FileStat {
pub:
	// size is the file size in bytes (0 for directories).
	size i64
	// is_dir reports whether the entry is a directory.
	is_dir bool
	// is_file reports whether the entry is a regular file.
	is_file bool
	// is_link reports whether the entry (or traversed leaf) is a symlink.
	is_link bool
	// modified_at is the last modification Unix timestamp in seconds.
	modified_at i64
	// mode is the POSIX permission/mode bits.
	mode u32
}

// ScopedFs is a filesystem handle confined to a single root directory.
// All paths passed to its methods are relative to `root`.
pub struct ScopedFs {
pub:
	// root is the absolute or relative directory every operation is
	// confined to. It is stored without a trailing separator.
	root string
}

// new_scoped_fs returns a ScopedFs confined to `root`.
// It returns an error when `root` is empty or contains a null byte.
// The root does not need to exist yet; `write` and `mkdir` create
// missing directories inside it.
pub fn new_scoped_fs(root string) !ScopedFs {
	trimmed := root.trim_space()
	if trimmed == '' {
		return error('vulpi.plugins.fs: root must not be empty')
	}
	if trimmed.contains('\0') {
		return error('vulpi.plugins.fs: root must not contain null bytes')
	}
	return ScopedFs{
		root: trimmed.trim_right('/\\')
	}
}

// clean_relative returns `path` with empty and `.` segments removed
// and separators normalised to `/`, using pure string logic. It
// returns an error for null bytes, absolute paths, and any `..`
// segment, so a cleaned path can never escape the scope root.
pub fn clean_relative(path string) !string {
	if path.contains('\0') {
		return error('vulpi.plugins.fs: null byte denied in path')
	}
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

// read returns the UTF-8/text contents of the file at the relative `path`.
// It uses descriptor-relative `openat` + `O_NOFOLLOW` on POSIX and returns
// an error when the path escapes the root or the file cannot be read.
pub fn (s ScopedFs) read(path string) !string {
	bytes := s.read_bytes(path)!
	return bytes.bytestr()
}

// read_bytes returns the raw bytes of the file at the relative `path`.
// It uses descriptor-relative `openat` + `O_NOFOLLOW` on POSIX.
pub fn (s ScopedFs) read_bytes(path string) ![]u8 {
	cleaned := clean_relative(path)!
	return platform_read_bytes(s.root, cleaned, path)
}

// write writes `content` to the file at the relative `path`, creating
// missing parent directories inside the root via descriptor-relative
// traversal.
pub fn (s ScopedFs) write(path string, content string) ! {
	s.write_bytes(path, content.bytes())!
}

// write_bytes writes raw `data` to the file at the relative `path`,
// creating missing parent directories inside the root via
// descriptor-relative traversal (`openat` + `O_NOFOLLOW` + `mkdirat`).
pub fn (s ScopedFs) write_bytes(path string, data []u8) ! {
	cleaned := clean_relative(path)!
	if cleaned == '' {
		return error('vulpi.plugins.fs: cannot write to root directory')
	}
	platform_write_bytes(s.root, cleaned, path, data)!
}

// list returns the sorted entry names inside the directory at the
// relative `path`. An empty path lists the root itself. It returns an
// error when the path escapes the root or cannot be listed.
pub fn (s ScopedFs) list(path string) ![]string {
	cleaned := clean_relative(path)!
	mut entries := platform_list_dir(s.root, cleaned, path)!
	entries.sort()
	return entries
}

// exists reports whether the relative `path` exists inside the root.
// A path that escapes the root never exists for this handle.
pub fn (s ScopedFs) exists(path string) bool {
	cleaned := clean_relative(path) or { return false }
	return platform_exists(s.root, cleaned, path)
}

// stat returns metadata for `path` inside the root, rejecting symlink
// escapes outside the root.
pub fn (s ScopedFs) stat(path string) !FileStat {
	cleaned := clean_relative(path)!
	return platform_stat(s.root, cleaned, path)
}

// mkdir creates the directory at `path` (including missing parents)
// inside the root using descriptor-relative `mkdirat` + `O_NOFOLLOW`.
pub fn (s ScopedFs) mkdir(path string) ! {
	cleaned := clean_relative(path)!
	platform_mkdir(s.root, cleaned, path)!
}

// remove deletes a file or empty directory at `path` inside the root
// without following symlinks outside the root. Refuses removing root.
pub fn (s ScopedFs) remove(path string) ! {
	cleaned := clean_relative(path)!
	if cleaned == '' {
		return error('vulpi.plugins.fs: cannot remove scope root')
	}
	platform_remove(s.root, cleaned, path)!
}

// copy copies a regular file from `src` to `dst` inside the root using
// descriptor-relative opens for both source and destination.
pub fn (s ScopedFs) copy(src string, dst string) ! {
	src_clean := clean_relative(src)!
	dst_clean := clean_relative(dst)!
	if src_clean == '' || dst_clean == '' {
		return error('vulpi.plugins.fs: copy source and destination must be file paths')
	}
	platform_copy(s.root, src_clean, src, dst_clean, dst)!
}
