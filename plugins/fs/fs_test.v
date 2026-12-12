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
	for path in ['../escape.txt', 'sub/../../escape.txt', '..', '/etc/passwd', 'C:/escape.txt'] {
		scoped.write(path, 'x') or { continue }
		assert false, 'expected traversal to be denied: ${path}'
	}
	for path in ['../secret', '/etc/passwd'] {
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

// test_symlink_escape_denied covers resolved-path containment: a
// symlink inside the root pointing outside must be rejected for read,
// write, and list, the outside file must stay unchanged, and normal
// in-root operations (including a symlink that stays inside) must work.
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
		scoped.list('link') or {
			assert os.read_file(os.join_path(outside, 'secret.txt'))! == 'outside'
			assert !os.exists(os.join_path(outside, 'new.txt'))
			assert !scoped.exists('link/secret.txt')
			scoped.write('after.txt', 'still works')!
			assert scoped.read('after.txt')! == 'still works'
			os.symlink(os.join_path(root, 'real.txt'), os.join_path(root, 'inner.txt'))!
			assert scoped.read('inner.txt')! == 'inside'
			return
		}
		assert false, 'expected symlink list to be denied'
	}
}

// test_new_scoped_fs_denies_empty_root covers empty-root denial.
fn test_new_scoped_fs_denies_empty_root() {
	new_scoped_fs('  ') or {
		assert err.msg().contains('root')
		return
	}
	assert false, 'expected empty root to be denied'
}
