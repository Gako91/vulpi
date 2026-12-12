// POSIX descriptor-relative (`openat` + `O_NOFOLLOW` + `readlinkat`)
// implementation for `vulpi.plugins.fs`, closing the check-then-open
// symlink TOCTOU race across Linux and macOS.
module fs

import os

#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <dirent.h>
#include <errno.h>

fn C.openat(dirfd i32, pathname &char, flags i32, ...int) i32
fn C.mkdirat(dirfd i32, pathname &char, mode u32) i32
fn C.unlinkat(dirfd i32, pathname &char, flags i32) i32
fn C.readlinkat(dirfd i32, pathname &char, buf &char, bufsiz uint) int
fn C.fstatat(dirfd i32, pathname &char, statbuf &C.stat, flags i32) i32
fn C.fstat(fd i32, statbuf &C.stat) i32
fn C.fdopendir(fd i32) voidptr
fn C.dup(fd i32) i32

const max_symlink_hops = 40

// open_root_fd opens the resolved scope root directory with O_DIRECTORY.
fn open_root_fd(root string) !(i32, string) {
	if !os.exists(root) {
		return error('vulpi.plugins.fs: root does not exist: "${root}"')
	}
	resolved_root := normalised_for_compare(os.real_path(root))
	fd := C.open(&char(resolved_root.str), C.O_RDONLY | C.O_DIRECTORY | C.O_CLOEXEC)
	if fd < 0 {
		return error('vulpi.plugins.fs: cannot open root "${root}": ${os.posix_get_error_msg(int(C.errno))}')
	}
	return fd, resolved_root
}

// posix_readlink_at reads a symlink relative to `dir_fd`.
fn posix_readlink_at(dir_fd i32, name string) !string {
	mut buf := []u8{len: 4096}
	n := C.readlinkat(dir_fd, &char(name.str), &char(buf.data), uint(buf.len - 1))
	if n < 0 {
		return error('vulpi.plugins.fs: readlinkat failed for "${name}": ${os.posix_get_error_msg(int(C.errno))}')
	}
	return buf[..int(n)].bytestr()
}

// normalize_abs_lexical collapses `.` and `..` segments in an absolute path.
fn normalize_abs_lexical(path string) string {
	mut stack := []string{}
	for seg in path.split('/') {
		if seg == '' || seg == '.' {
			continue
		}
		if seg == '..' {
			if stack.len > 0 {
				stack.pop()
			}
			continue
		}
		stack << seg
	}
	return '/' + stack.join('/')
}

// resolve_symlink_in_root resolves a symlink `target` encountered at
// `dir_parts` inside `resolved_root`. Returns the new root-relative
// path segments, or an error if the symlink escapes `resolved_root`.
fn resolve_symlink_in_root(resolved_root string, dir_parts []string, target string, orig_path string) ![]string {
	if target == '' {
		return error('vulpi.plugins.fs: empty symlink target in "${orig_path}"')
	}
	if target.starts_with('/') {
		norm_target := normalize_abs_lexical(target)
		canon := normalize_abs_lexical(resolved_existing(norm_target))
		if resolved_root == '/' {
			if canon == '/' {
				return []string{}
			}
			return canon.trim_left('/').split('/')
		}
		if canon == resolved_root {
			return []string{}
		}
		prefix := resolved_root + '/'
		if !canon.starts_with(prefix) {
			return error('vulpi.plugins.fs: symlink escape denied: "${orig_path}" resolves outside the root')
		}
		rel := canon[prefix.len..]
		if rel == '' {
			return []string{}
		}
		return rel.split('/')
	}
	mut stack := dir_parts.clone()
	for seg in target.split('/') {
		if seg == '' || seg == '.' {
			continue
		}
		if seg == '..' {
			if stack.len == 0 {
				return error('vulpi.plugins.fs: symlink escape denied: "${orig_path}" resolves outside the root')
			}
			stack.pop()
			continue
		}
		stack << seg
	}
	return stack
}

// open_parent_dir_fd traverses `parts[..parts.len-1]` from `root_fd`
// using `openat(..., O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)` and
// resolving any in-root symlinks via `readlinkat`.
fn open_parent_dir_fd(root_fd i32, resolved_root string, initial_parts []string, orig_path string, create_missing bool) !(i32, string, []string, bool) {
	mut parts := initial_parts.clone()
	mut hops := 0
	mut saw_link := false
	for {
		if parts.len == 0 {
			return error('vulpi.plugins.fs: symlink escape denied or resolves to root: "${orig_path}"')
		}
		mut cur_fd := C.dup(root_fd)
		if cur_fd < 0 {
			return error('vulpi.plugins.fs: dup failed: ${os.posix_get_error_msg(int(C.errno))}')
		}
		mut restarted := false
		for i := 0; i < parts.len - 1; i++ {
			seg := parts[i]
			mut next_fd := C.openat(cur_fd, &char(seg.str), C.O_RDONLY | C.O_DIRECTORY | C.O_NOFOLLOW | C.O_CLOEXEC)
			if next_fd < 0 {
				mut err_no := int(C.errno)
				if create_missing && err_no == C.ENOENT {
					if C.mkdirat(cur_fd, &char(seg.str), 0o755) != 0 {
						mk_err := int(C.errno)
						if mk_err != C.EEXIST {
							C.close(cur_fd)
							return error('vulpi.plugins.fs: cannot create directory "${seg}": ${os.posix_get_error_msg(mk_err)}')
						}
					}
					next_fd = C.openat(cur_fd, &char(seg.str), C.O_RDONLY | C.O_DIRECTORY | C.O_NOFOLLOW | C.O_CLOEXEC)
					if next_fd < 0 {
						err_no = int(C.errno)
					}
				}
				if next_fd < 0 && (err_no == C.ELOOP || err_no == C.ENOTDIR) {
					if target := posix_readlink_at(cur_fd, seg) {
						C.close(cur_fd)
						saw_link = true
						hops++
						if hops > max_symlink_hops {
							return error('vulpi.plugins.fs: too many symlink hops for "${orig_path}"')
						}
						dir_prefix := parts[..i].clone()
						mut next_parts := resolve_symlink_in_root(resolved_root, dir_prefix,
							target, orig_path)!
						next_parts << parts[i + 1..]
						parts = next_parts.clone()
						restarted = true
						break
					}
				}
				if next_fd < 0 {
					C.close(cur_fd)
					return error('vulpi.plugins.fs: cannot open "${orig_path}": ${os.posix_get_error_msg(err_no)}')
				}
			}
			C.close(cur_fd)
			cur_fd = next_fd
		}
		if restarted {
			continue
		}
		return cur_fd, parts[parts.len - 1], parts[..parts.len - 1].clone(), saw_link
	}
	return error('vulpi.plugins.fs: unreachable')
}

// nix_open_file_for_read opens a file inside `root` for reading with `O_NOFOLLOW`.
fn nix_open_file_for_read(root string, cleaned string, orig_path string) !i32 {
	if cleaned == '' {
		return error('vulpi.plugins.fs: cannot read root directory')
	}
	root_fd, resolved_root := open_root_fd(root)!
	defer { C.close(root_fd) }
	mut parts := cleaned.split('/')
	mut hops := 0
	for {
		parent_fd, leaf, parent_parts, _ := open_parent_dir_fd(root_fd, resolved_root,
			parts, orig_path, false)!
		fd := C.openat(parent_fd, &char(leaf.str), C.O_RDONLY | C.O_NOFOLLOW | C.O_CLOEXEC)
		if fd >= 0 {
			C.close(parent_fd)
			mut st := C.stat{}
			if C.fstat(fd, &st) == 0 && (u32(st.st_mode) & u32(C.S_IFMT)) == u32(C.S_IFDIR) {
				C.close(fd)
				return error('vulpi.plugins.fs: "${orig_path}" is a directory')
			}
			return fd
		}
		err_no := int(C.errno)
		if err_no == C.ELOOP {
			target := posix_readlink_at(parent_fd, leaf) or {
				C.close(parent_fd)
				return err
			}
			C.close(parent_fd)
			hops++
			if hops > max_symlink_hops {
				return error('vulpi.plugins.fs: too many symlink hops for "${orig_path}"')
			}
			parts = resolve_symlink_in_root(resolved_root, parent_parts, target, orig_path)!
			continue
		}
		C.close(parent_fd)
		return error('vulpi.plugins.fs: cannot open "${orig_path}": ${os.posix_get_error_msg(err_no)}')
	}
	return error('vulpi.plugins.fs: unreachable')
}

// nix_open_file_for_write opens or creates a file inside `root` for writing with `O_NOFOLLOW`.
fn nix_open_file_for_write(root string, cleaned string, orig_path string) !i32 {
	os.mkdir_all(root)!
	root_fd, resolved_root := open_root_fd(root)!
	defer { C.close(root_fd) }
	mut parts := cleaned.split('/')
	mut hops := 0
	for {
		parent_fd, leaf, parent_parts, _ := open_parent_dir_fd(root_fd, resolved_root,
			parts, orig_path, true)!
		fd := C.openat(parent_fd, &char(leaf.str), C.O_WRONLY | C.O_CREAT | C.O_TRUNC | C.O_NOFOLLOW | C.O_CLOEXEC,
			0o644)
		if fd >= 0 {
			C.close(parent_fd)
			return fd
		}
		err_no := int(C.errno)
		if err_no == C.ELOOP {
			target := posix_readlink_at(parent_fd, leaf) or {
				C.close(parent_fd)
				return err
			}
			C.close(parent_fd)
			hops++
			if hops > max_symlink_hops {
				return error('vulpi.plugins.fs: too many symlink hops for "${orig_path}"')
			}
			parts = resolve_symlink_in_root(resolved_root, parent_parts, target, orig_path)!
			continue
		}
		C.close(parent_fd)
		return error('vulpi.plugins.fs: cannot open "${orig_path}" for write: ${os.posix_get_error_msg(err_no)}')
	}
	return error('vulpi.plugins.fs: unreachable')
}

// write_all_fd writes all bytes of `data` to `fd`.
fn write_all_fd(fd i32, data []u8, orig_path string) ! {
	mut offset := 0
	for offset < data.len {
		n := C.write(fd, unsafe { &u8(data.data) + offset }, uint(data.len - offset))
		if n < 0 {
			err_no := int(C.errno)
			if err_no == C.EINTR {
				continue
			}
			return error('vulpi.plugins.fs: write failed for "${orig_path}": ${os.posix_get_error_msg(err_no)}')
		}
		if n == 0 {
			return error('vulpi.plugins.fs: short write for "${orig_path}"')
		}
		offset += int(n)
	}
}

// read_all_fd reads all bytes from `fd`.
fn read_all_fd(fd i32, orig_path string) ![]u8 {
	mut out := []u8{}
	mut buf := []u8{len: 16384}
	for {
		n := C.read(fd, buf.data, uint(buf.len))
		if n < 0 {
			err_no := int(C.errno)
			if err_no == C.EINTR {
				continue
			}
			return error('vulpi.plugins.fs: read failed for "${orig_path}": ${os.posix_get_error_msg(err_no)}')
		}
		if n == 0 {
			break
		}
		out << buf[..int(n)]
	}
	return out
}

// platform_read_bytes reads a file descriptor-relatively on POSIX.
fn platform_read_bytes(root string, cleaned string, orig_path string) ![]u8 {
	fd := nix_open_file_for_read(root, cleaned, orig_path)!
	defer { C.close(fd) }
	return read_all_fd(fd, orig_path)
}

// platform_write_bytes writes bytes descriptor-relatively on POSIX.
fn platform_write_bytes(root string, cleaned string, orig_path string, data []u8) ! {
	fd := nix_open_file_for_write(root, cleaned, orig_path)!
	defer { C.close(fd) }
	write_all_fd(fd, data, orig_path)!
}

// nix_open_dir_fd opens a directory inside `root` with `O_DIRECTORY | O_NOFOLLOW`.
fn nix_open_dir_fd(root string, cleaned string, orig_path string) !i32 {
	root_fd, resolved_root := open_root_fd(root)!
	if cleaned == '' {
		return root_fd
	}
	defer { C.close(root_fd) }
	mut parts := cleaned.split('/')
	mut hops := 0
	for {
		if parts.len == 0 {
			return C.dup(root_fd)
		}
		parent_fd, leaf, parent_parts, _ := open_parent_dir_fd(root_fd, resolved_root,
			parts, orig_path, false)!
		fd := C.openat(parent_fd, &char(leaf.str), C.O_RDONLY | C.O_DIRECTORY | C.O_NOFOLLOW | C.O_CLOEXEC)
		if fd >= 0 {
			C.close(parent_fd)
			return fd
		}
		err_no := int(C.errno)
		if err_no == C.ELOOP || err_no == C.ENOTDIR {
			if target := posix_readlink_at(parent_fd, leaf) {
				C.close(parent_fd)
				hops++
				if hops > max_symlink_hops {
					return error('vulpi.plugins.fs: too many symlink hops for "${orig_path}"')
				}
				parts = resolve_symlink_in_root(resolved_root, parent_parts, target, orig_path)!
				continue
			}
		}
		C.close(parent_fd)
		return error('vulpi.plugins.fs: cannot open directory "${orig_path}": ${os.posix_get_error_msg(err_no)}')
	}
	return error('vulpi.plugins.fs: unreachable')
}

// platform_list_dir lists directory entries descriptor-relatively on POSIX.
fn platform_list_dir(root string, cleaned string, orig_path string) ![]string {
	dir_fd := nix_open_dir_fd(root, cleaned, orig_path)!
	listing := C.fdopendir(dir_fd)
	if isnil(listing) {
		C.close(dir_fd)
		return error('vulpi.plugins.fs: fdopendir failed for "${orig_path}"')
	}
	defer { C.closedir(listing) }
	mut entries := []string{}
	for {
		ent := C.readdir(listing)
		if isnil(ent) {
			break
		}
		unsafe {
			name := &u8(&ent.d_name[0])
			if name[0] == 0 || (name[0] == `.` && name[1] == 0)
				|| (name[0] == `.` && name[1] == `.` && name[2] == 0) {
				continue
			}
			entries << tos(name, vstrlen(name)).clone()
		}
	}
	return entries
}

// platform_stat inspects an entry descriptor-relatively on POSIX.
fn platform_stat(root string, cleaned string, orig_path string) !FileStat {
	root_fd, resolved_root := open_root_fd(root)!
	defer { C.close(root_fd) }
	mut st := C.stat{}
	if cleaned == '' {
		if C.fstat(root_fd, &st) != 0 {
			return error('vulpi.plugins.fs: stat failed for root: ${os.posix_get_error_msg(int(C.errno))}')
		}
		return stat_from_c(st, false)
	}
	mut parts := cleaned.split('/')
	mut hops := 0
	mut saw_link := false
	for {
		if parts.len == 0 {
			if C.fstat(root_fd, &st) != 0 {
				return error('vulpi.plugins.fs: stat failed for "${orig_path}"')
			}
			return stat_from_c(st, saw_link)
		}
		parent_fd, leaf, parent_parts, parent_saw_link := open_parent_dir_fd(root_fd,
			resolved_root, parts, orig_path, false)!
		if parent_saw_link {
			saw_link = true
		}
		if C.fstatat(parent_fd, &char(leaf.str), &st, C.AT_SYMLINK_NOFOLLOW) != 0 {
			err_no := int(C.errno)
			C.close(parent_fd)
			return error('vulpi.plugins.fs: stat failed for "${orig_path}": ${os.posix_get_error_msg(err_no)}')
		}
		mode := u32(st.st_mode)
		if (mode & u32(C.S_IFMT)) == u32(C.S_IFLNK) {
			saw_link = true
			target := posix_readlink_at(parent_fd, leaf) or {
				C.close(parent_fd)
				return err
			}
			C.close(parent_fd)
			hops++
			if hops > max_symlink_hops {
				return error('vulpi.plugins.fs: too many symlink hops for "${orig_path}"')
			}
			parts = resolve_symlink_in_root(resolved_root, parent_parts, target, orig_path)!
			continue
		}
		C.close(parent_fd)
		return stat_from_c(st, saw_link)
	}
	return error('vulpi.plugins.fs: unreachable')
}

// stat_from_c converts a `C.stat` struct to `FileStat`.
fn stat_from_c(st C.stat, saw_link bool) FileStat {
	mode := u32(st.st_mode)
	ftype := mode & u32(C.S_IFMT)
	return FileStat{
		size:        i64(st.st_size)
		is_dir:      ftype == u32(C.S_IFDIR)
		is_file:     ftype == u32(C.S_IFREG)
		is_link:     saw_link || ftype == u32(C.S_IFLNK)
		modified_at: i64(st.st_mtime)
		mode:        mode & 0o7777
	}
}

// platform_exists reports whether an entry exists safely inside `root`.
fn platform_exists(root string, cleaned string, orig_path string) bool {
	_ = platform_stat(root, cleaned, orig_path) or { return false }
	return true
}

// platform_mkdir creates directories descriptor-relatively on POSIX.
fn platform_mkdir(root string, cleaned string, orig_path string) ! {
	os.mkdir_all(root)!
	if cleaned == '' {
		return
	}
	root_fd, resolved_root := open_root_fd(root)!
	defer { C.close(root_fd) }
	parts := cleaned.split('/')
	parent_fd, leaf, _, _ := open_parent_dir_fd(root_fd, resolved_root, parts, orig_path,
		true)!
	defer { C.close(parent_fd) }
	if C.mkdirat(parent_fd, &char(leaf.str), 0o755) != 0 {
		err_no := int(C.errno)
		if err_no != C.EEXIST {
			return error('vulpi.plugins.fs: mkdir "${orig_path}" failed: ${os.posix_get_error_msg(err_no)}')
		}
		// Ensure existing entry is a directory inside root (not an escaping symlink).
		mut st := C.stat{}
		if C.fstatat(parent_fd, &char(leaf.str), &st, C.AT_SYMLINK_NOFOLLOW) != 0 {
			return error('vulpi.plugins.fs: mkdir "${orig_path}" failed: ${os.posix_get_error_msg(int(C.errno))}')
		}
		if (u32(st.st_mode) & u32(C.S_IFMT)) == u32(C.S_IFLNK) {
			target := posix_readlink_at(parent_fd, leaf)!
			_ = resolve_symlink_in_root(resolved_root, parts[..parts.len - 1], target,
				orig_path)!
		} else if (u32(st.st_mode) & u32(C.S_IFMT)) != u32(C.S_IFDIR) {
			return error('vulpi.plugins.fs: "${orig_path}" exists and is not a directory')
		}
	}
}

// platform_remove removes a file or empty directory descriptor-relatively.
fn platform_remove(root string, cleaned string, orig_path string) ! {
	root_fd, resolved_root := open_root_fd(root)!
	defer { C.close(root_fd) }
	parts := cleaned.split('/')
	parent_fd, leaf, parent_parts, _ := open_parent_dir_fd(root_fd, resolved_root, parts,
		orig_path, false)!
	defer { C.close(parent_fd) }
	mut st := C.stat{}
	if C.fstatat(parent_fd, &char(leaf.str), &st, C.AT_SYMLINK_NOFOLLOW) != 0 {
		err_no := int(C.errno)
		return error('vulpi.plugins.fs: remove "${orig_path}" failed: ${os.posix_get_error_msg(err_no)}')
	}
	ftype := u32(st.st_mode) & u32(C.S_IFMT)
	if ftype == u32(C.S_IFLNK) {
		target := posix_readlink_at(parent_fd, leaf)!
		_ = resolve_symlink_in_root(resolved_root, parent_parts, target, orig_path)!
	}
	flags := if ftype == u32(C.S_IFDIR) { C.AT_REMOVEDIR } else { 0 }
	if C.unlinkat(parent_fd, &char(leaf.str), flags) != 0 {
		return error('vulpi.plugins.fs: remove "${orig_path}" failed: ${os.posix_get_error_msg(int(C.errno))}')
	}
}

// platform_copy copies `src` to `dst` descriptor-to-descriptor on POSIX.
fn platform_copy(root string, src_clean string, src_orig string, dst_clean string, dst_orig string) ! {
	src_fd := nix_open_file_for_read(root, src_clean, src_orig)!
	defer { C.close(src_fd) }
	dst_fd := nix_open_file_for_write(root, dst_clean, dst_orig)!
	defer { C.close(dst_fd) }
	mut buf := []u8{len: 32768}
	for {
		n := C.read(src_fd, buf.data, uint(buf.len))
		if n < 0 {
			err_no := int(C.errno)
			if err_no == C.EINTR {
				continue
			}
			return error('vulpi.plugins.fs: copy read failed: ${os.posix_get_error_msg(err_no)}')
		}
		if n == 0 {
			break
		}
		write_all_fd(dst_fd, buf[..int(n)], dst_orig)!
	}
}
