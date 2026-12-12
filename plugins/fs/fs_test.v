module fs

import os

// make_test_root returns a unique temporary root and ensures it is empty.
fn make_test_root(name string) string {
	root := os.join_path(os.temp_dir(), 'vulpi_plugins_fs_${name}_${os.getpid()}')
	os.rmdir_all(root) or {}
	return root
}

// test_write_read_and_list covers the scoped happy path in /tmp.
fn test_write_read_and_list() {
	root := make_test_root('happy')
	defer { os.rmdir_all(root) or {} }
	scoped := new_scoped_fs(root)!
	scoped.write('sub/hello.txt', 'hello')!
	assert scoped.read('sub/hello.txt')! == 'hello'
	assert scoped.read('./sub//hello.txt')! == 'hello'
	assert scoped.exists('sub/hello.txt')
	assert !scoped.exists('missing.txt')
	assert scoped.list('')! == ['sub']
	assert scoped.list('sub')! == ['hello.txt']
}

// test_denies_traversal covers `..` and absolute-path denial.
fn test_denies_traversal() {
	root := make_test_root('deny')
	defer { os.rmdir_all(root) or {} }
	scoped := new_scoped_fs(root)!
	for path in ['../escape.txt', 'sub/../../escape.txt', '..', '/etc/passwd', 'C:/escape.txt',
		'a\x00b.txt'] {
		scoped.write(path, 'x') or { continue }
		assert false, 'expected traversal to be denied: ${path}'
	}
	for path in ['../secret', '/etc/passwd', 'a\x00b'] {
		scoped.read(path) or { continue }
		assert false, 'expected traversal read to be denied: ${path}'
	}
	scoped.list('..') or { return }
	assert false, 'expected traversal list to be denied'
}

// test_clean_relative_and_resolve covers the pure cleaning logic.
fn test_clean_relative_and_resolve() {
	assert clean_relative('a/./b//c.txt')! == 'a/b/c.txt'
	assert clean_relative('')! == ''
	assert clean_relative('a\\b.txt')! == 'a/b.txt'
	clean_relative('../x') or {
		assert err.msg().contains('traversal')
		scoped := new_scoped_fs('/tmp/root')!
		assert scoped.resolve('a.txt')! == '/tmp/root/a.txt'
		assert scoped.resolve('')! == '/tmp/root'
		return
	}
	assert false, 'expected traversal to be denied'
}

// test_symlink_escape_denied covers descriptor-relative containment: a
// symlink inside the root pointing outside must be rejected for read,
// write, list, stat, copy, and remove, the outside file must stay
// unchanged, and normal in-root symlinks must work.
fn test_symlink_escape_denied() {
	$if !windows {
		root := make_test_root('symlink')
		outside := os.join_path(os.temp_dir(), 'vulpi_plugins_fs_outside_${os.getpid()}')
		os.rmdir_all(outside) or {}
		defer { os.rmdir_all(root) or {} }
		defer { os.rmdir_all(outside) or {} }
		os.mkdir_all(outside)!
		os.write_file(os.join_path(outside, 'secret.txt'), 'outside')!
		scoped := new_scoped_fs(root)!
		scoped.write('real.txt', 'inside')!
		assert scoped.read('real.txt')! == 'inside'
		os.symlink(outside, os.join_path(root, 'link'))!
		os.symlink(os.join_path(outside, 'secret.txt'), os.join_path(root, 'filelink.txt'))!
		for escaped in ['link/secret.txt', 'filelink.txt'] {
			scoped.read(escaped) or { continue }
			assert false, 'expected symlink read to be denied: ${escaped}'
		}
		for escaped in ['link/secret.txt', 'link/new.txt', 'filelink.txt'] {
			scoped.write(escaped, 'pwned') or { continue }
			assert false, 'expected symlink write to be denied: ${escaped}'
		}
		for escaped in ['link/secret.txt', 'filelink.txt', 'link'] {
			scoped.stat(escaped) or { continue }
			assert false, 'expected symlink stat to be denied: ${escaped}'
		}
		scoped.remove('filelink.txt') or {
			scoped.list('link') or {
				assert os.read_file(os.join_path(outside, 'secret.txt'))! == 'outside'
				assert !os.exists(os.join_path(outside, 'new.txt'))
				assert !scoped.exists('link/secret.txt')
				scoped.write('after.txt', 'still works')!
				assert scoped.read('after.txt')! == 'still works'
				os.symlink(os.join_path(root, 'real.txt'), os.join_path(root, 'inner.txt'))!
				assert scoped.read('inner.txt')! == 'inside'
				// Relative symlink inside a subdir pointing to ../real.txt works too.
				scoped.mkdir('sub')!
				os.symlink('../real.txt', os.join_path(root, 'sub/rel.txt'))!
				assert scoped.read('sub/rel.txt')! == 'inside'
				// Relative symlink escaping root via ../.. is denied.
				os.symlink('../../outside.txt', os.join_path(root, 'sub/badrel.txt'))!
				mut bad_rel_denied := false
				scoped.read('sub/badrel.txt') or { bad_rel_denied = true }
				assert bad_rel_denied
				return
			}
			assert false, 'expected symlink list to be denied'
		}
		assert false, 'expected symlink remove to be denied'
	}
}

// test_stat_mkdir_copy_remove_and_binary covers extended fs operations.
fn test_stat_mkdir_copy_remove_and_binary() {
	root := make_test_root('extended')
	defer { os.rmdir_all(root) or {} }
	scoped := new_scoped_fs(root)!
	scoped.mkdir('assets/bin')!
	dir_st := scoped.stat('assets/bin')!
	assert dir_st.is_dir
	assert !dir_st.is_file

	raw := [u8(0), 1, 2, 127, 128, 255]
	scoped.write_bytes('assets/bin/blob.dat', raw)!
	got := scoped.read_bytes('assets/bin/blob.dat')!
	assert got == raw

	file_st := scoped.stat('assets/bin/blob.dat')!
	assert file_st.is_file
	assert !file_st.is_dir
	assert file_st.size == 6

	scoped.copy('assets/bin/blob.dat', 'assets/copy.dat')!
	assert scoped.read_bytes('assets/copy.dat')! == raw

	scoped.remove('assets/copy.dat')!
	assert !scoped.exists('assets/copy.dat')
	scoped.remove('assets/bin/blob.dat')!
	scoped.remove('assets/bin')!
	assert !scoped.exists('assets/bin')
}

// test_new_scoped_fs_denies_empty_root covers empty-root denial.
fn test_new_scoped_fs_denies_empty_root() {
	new_scoped_fs('  ') or {
		assert err.msg().contains('root')
		return
	}
	assert false, 'expected empty root to be denied'
}
