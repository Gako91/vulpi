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

// test_new_scoped_fs_denies_empty_root covers empty-root denial.
fn test_new_scoped_fs_denies_empty_root() {
	new_scoped_fs('  ') or {
		assert err.msg().contains('root')
		return
	}
	assert false, 'expected empty root to be denied'
}
