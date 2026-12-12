module storage

import os

// make_test_root returns a unique temporary root and ensures it is empty.
fn make_test_root(name string) string {
	root := os.join_path(os.temp_dir(), 'vulpi_plugins_storage_${name}_${os.getpid()}')
	os.rmdir_all(root) or {}
	return root
}

// test_set_get_list_delete covers the happy path and persistence.
fn test_set_get_list_delete() {
	root := make_test_root('happy')
	defer { os.rmdir_all(root) or {} }
	store := new_store(root)!
	assert store.list()! == []string{}
	store.set('theme', 'dark')!
	store.set('lang', 'en-US')!
	assert store.get('theme')! == 'dark'
	assert store.has('theme')
	assert !store.has('missing')
	assert store.list()! == ['lang', 'theme']
	// The file on disk holds one JSON string, so a fresh store sees it.
	assert os.read_file(os.join_path(root, 'theme.json'))! == '"dark"'
	reopened := new_store(root)!
	assert reopened.get('lang')! == 'en-US'
	store.set('theme', 'light')!
	assert store.get('theme')! == 'light'
	store.delete('theme')!
	assert !store.has('theme')
	assert store.list()! == ['lang']
}

// test_json_round_trip covers values needing JSON escapes.
fn test_json_round_trip() {
	root := make_test_root('json')
	defer { os.rmdir_all(root) or {} }
	store := new_store(root)!
	value := 'a "quoted" \\ path\nnext\tline'
	store.set('note', value)!
	assert os.read_file(os.join_path(root, 'note.json'))! == '"a \\"quoted\\" \\\\ path\\nnext\\tline"'
	assert store.get('note')! == value
	assert decode_json_string(encode_json_string(value))! == value
	assert encode_json_string('plain') == '"plain"'
	decode_json_string('not json') or {
		assert err.msg().contains('JSON string')
		return
	}
	assert false, 'expected non-JSON entry to be denied'
}

// test_get_and_delete_missing_key covers missing-key errors.
fn test_get_and_delete_missing_key() {
	root := make_test_root('missing')
	defer { os.rmdir_all(root) or {} }
	store := new_store(root)!
	store.get('nope') or {
		assert err.msg().contains('not found')
		store.delete('nope') or {
			assert err.msg().contains('not found')
			return
		}
		assert false, 'expected delete of missing key to fail'
	}
	assert false, 'expected get of missing key to fail'
}

// test_validate_key_denies_traversal covers traversal and unsafe keys.
fn test_validate_key_denies_traversal() {
	root := make_test_root('deny')
	defer { os.rmdir_all(root) or {} }
	escape := os.join_path(os.dir(root), 'escape.json')
	os.rm(escape) or {}
	defer { os.rm(escape) or {} }
	store := new_store(root)!
	for key in ['', '  ', ' key', '../escape', '..', '.', 'a/b', 'a\\b', '/abs', 'C:key', 'a..b',
		'a b', 'a:b'] {
		store.set(key, 'x') or { continue }
		assert false, 'expected key to be denied: "${key}"'
	}
	for key in ['../escape', 'a/b'] {
		store.get(key) or { continue }
		assert false, 'expected get key to be denied: "${key}"'
	}
	validate_key('user.name-1_2')!
	assert file_name('theme')! == 'theme.json'
	assert !os.exists(escape)
}

// test_symlink_escape_denied covers resolved-path containment via the
// scoped fs: an entry file that is a symlink to a file outside the
// root must be rejected for get, set, and delete, the outside file
// must stay unchanged, and normal in-root keys must still work.
fn test_symlink_escape_denied() {
	$if !windows {
		root := make_test_root('symlink')
		outside := os.join_path(os.temp_dir(), 'vulpi_plugins_storage_outside_${os.getpid()}')
		os.rmdir_all(outside) or {}
		defer { os.rmdir_all(root) or {} }
		defer { os.rmdir_all(outside) or {} }
		os.mkdir_all(outside)!
		outside_file := os.join_path(outside, 'escape.json')
		os.write_file(outside_file, '"outside"')!
		store := new_store(root)!
		store.set('theme', 'dark')!
		assert store.get('theme')! == 'dark'
		os.mkdir_all(root)!
		os.symlink(outside_file, os.join_path(root, 'escape.json'))!
		store.get('escape') or {
			store.set('escape', 'pwned') or {
				store.delete('escape') or {
					assert os.read_file(outside_file)! == '"outside"'
					assert !store.has('escape')
					store.set('after', 'still works')!
					assert store.get('after')! == 'still works'
					assert store.list()! == ['after', 'theme']
					return
				}
				assert false, 'expected symlink delete to be denied'
			}
			assert false, 'expected symlink set to be denied'
		}
		assert false, 'expected symlink get to be denied'
	}
}

// test_new_store_denies_empty_root covers empty-root denial.
fn test_new_store_denies_empty_root() {
	new_store('  ') or {
		assert err.msg().contains('root')
		return
	}
	assert false, 'expected empty root to be denied'
}
