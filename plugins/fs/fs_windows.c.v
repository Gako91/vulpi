// Windows implementation for `vulpi.plugins.fs`, enforcing lexical
// cleaning, resolved-path containment, and reparse-point checks.
module fs

import os

const file_attribute_reparse_point = u32(0x400)
const invalid_file_attributes = u32(0xffffffff)

fn C.GetFileAttributesW(&u16) u32

// is_windows_reparse_point reports whether `path` is a Windows junction or symlink.
fn is_windows_reparse_point(path string) bool {
	attrs := C.GetFileAttributesW(path.to_wide())
	if attrs == invalid_file_attributes {
		return false
	}
	return (attrs & file_attribute_reparse_point) != 0
}

// resolve_safe_windows resolves `orig_path` under `root` and rejects
// reparse points escaping the root.
fn resolve_safe_windows(root string, orig_path string) !string {
	s := ScopedFs{
		root: root
	}
	resolved := s.resolve(orig_path)!
	if is_windows_reparse_point(resolved) {
		s.check_contained(resolved, orig_path)!
	}
	return resolved
}

// platform_read_bytes reads bytes from `orig_path` on Windows.
fn platform_read_bytes(root string, _cleaned string, orig_path string) ![]u8 {
	resolved := resolve_safe_windows(root, orig_path)!
	return os.read_bytes(resolved)!
}

// platform_write_bytes writes bytes to `orig_path` on Windows.
fn platform_write_bytes(root string, cleaned string, orig_path string, data []u8) ! {
	platform_write_bytes_atomic(root, cleaned, orig_path, data, 0o600)!
}

// platform_write_bytes_atomic writes bytes atomically via a temporary file
// and `os.mv` on Windows after checking parent segments for reparse points.
fn platform_write_bytes_atomic(root string, cleaned string, orig_path string, data []u8, _mode u32) ! {
	if cleaned == '' {
		return error('vulpi.plugins.fs: cannot overwrite scope root')
	}
	s := ScopedFs{
		root: root
	}
	resolved := s.resolve(orig_path)!
	parent := os.dir(resolved)
	if parent != '' && parent != resolved {
		os.mkdir_all(parent)!
	}
	if platform_has_link_below(root, cleaned, orig_path)! {
		s.check_contained(resolved, orig_path)!
	}
	tmp := os.join_path(parent, '.vulpi.tmp.${os.getpid()}')
	os.write_file_array(tmp, data) or {
		os.rm(tmp) or {}
		return err
	}
	os.mv(tmp, resolved) or {
		os.rm(tmp) or {}
		return err
	}
}

// platform_list_dir lists directory entries on Windows.
fn platform_list_dir(root string, _cleaned string, orig_path string) ![]string {
	resolved := resolve_safe_windows(root, orig_path)!
	return os.ls(resolved)!
}

// platform_stat inspects file metadata on Windows.
fn platform_stat(root string, _cleaned string, orig_path string) !FileStat {
	resolved := resolve_safe_windows(root, orig_path)!
	if !os.exists(resolved) {
		return error('vulpi.plugins.fs: path not found: "${orig_path}"')
	}
	st := os.stat(resolved)!
	return FileStat{
		size:        i64(st.size)
		is_dir:      os.is_dir(resolved)
		is_file:     os.is_file(resolved)
		is_link:     os.is_link(resolved) || is_windows_reparse_point(resolved)
		modified_at: i64(st.mtime)
		mode:        u32(st.mode)
	}
}

// platform_exists reports whether `orig_path` exists safely on Windows.
fn platform_exists(root string, _cleaned string, orig_path string) bool {
	resolved := resolve_safe_windows(root, orig_path) or { return false }
	return os.exists(resolved)
}

// platform_mkdir creates directories safely on Windows.
fn platform_mkdir(root string, _cleaned string, orig_path string) ! {
	s := ScopedFs{
		root: root
	}
	resolved := s.resolve(orig_path)!
	os.mkdir_all(resolved)!
	_ = resolve_safe_windows(root, orig_path)!
}

// platform_remove removes a file or empty directory on Windows.
fn platform_remove(root string, _cleaned string, orig_path string) ! {
	resolved := resolve_safe_windows(root, orig_path)!
	if os.is_dir(resolved) {
		os.rmdir(resolved)!
	} else {
		os.rm(resolved)!
	}
}

// platform_copy copies a file safely on Windows.
fn platform_copy(root string, src_clean string, src_orig string, dst_clean string, dst_orig string) ! {
	data := platform_read_bytes(root, src_clean, src_orig)!
	platform_write_bytes(root, dst_clean, dst_orig, data)!
}

// platform_has_link_below checks whether any path component under `root` is a
// Windows reparse point or symlink.
fn platform_has_link_below(root string, cleaned string, orig_path string) !bool {
	if cleaned == '' {
		return false
	}
	mut cur := root
	for seg in cleaned.split('/') {
		cur = os.join_path(cur, seg)
		if !os.exists(cur) && !os.is_link(cur) {
			return false
		}
		if os.is_link(cur) || is_windows_reparse_point(cur) {
			return true
		}
	}
	_ = orig_path
	return false
}

// platform_move moves a file or directory safely within `root` on Windows.
fn platform_move(root string, _src_clean string, src_orig string, _dst_clean string, dst_orig string) ! {
	s := ScopedFs{
		root: root
	}
	src_resolved := resolve_safe_windows(root, src_orig)!
	dst_resolved := s.resolve(dst_orig)!
	parent := os.dir(dst_resolved)
	if parent != '' && parent != dst_resolved {
		os.mkdir_all(parent)!
	}
	_ = resolve_safe_windows(root, dst_orig)!
	os.mv(src_resolved, dst_resolved)!
}

// platform_canonical_path resolves the canonical path inside `root` on Windows.
fn platform_canonical_path(root string, _cleaned string, orig_path string) !string {
	s := ScopedFs{
		root: root
	}
	resolved := resolve_safe_windows(root, orig_path)!
	if !os.exists(resolved) {
		return error('vulpi.plugins.fs: canonical_path target does not exist: "${orig_path}"')
	}
	canon := os.real_path(resolved)
	s.check_contained(canon, orig_path)!
	return canon
}
