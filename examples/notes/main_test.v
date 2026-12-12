module main

import os
import vulpi.capabilities

// make_test_data_dir returns a unique temporary data directory.
fn make_test_data_dir(name string) string {
	dir := os.join_path(os.temp_dir(), 'vulpi_notes_${name}_${os.getpid()}')
	os.rmdir_all(dir) or {}
	return dir
}

// test_notes_persist_across_fresh_store proves a fresh store over the
// same directory sees notes saved by an earlier store, in order.
fn test_notes_persist_across_fresh_store() {
	data_dir := make_test_data_dir('persist')
	defer { os.rmdir_all(data_dir) or {} }
	mut store := new_notes_store(data_dir)!
	assert store.count() == 0
	assert store.list() == ''
	assert store.save('First note')! == 'ok'
	assert store.save('Second note')! == 'ok'
	assert store.count() == 2
	assert store.list() == 'First note\nSecond note'
	reopened := new_notes_store(data_dir)!
	assert reopened.count() == 2
	assert reopened.list() == 'First note\nSecond note'
}

// test_notes_save_rejects_empty still rejects blank notes and does
// not persist them.
fn test_notes_save_rejects_empty() {
	data_dir := make_test_data_dir('empty')
	defer { os.rmdir_all(data_dir) or {} }
	mut store := new_notes_store(data_dir)!
	store.save('   ') or {
		assert err.msg().contains('must not be empty')
		reopened := new_notes_store(data_dir)!
		assert reopened.count() == 0
		return
	}
	assert false, 'expected empty note to be denied'
}

// test_notes_capability_denied_without_grant keeps the capability
// check deny-by-default for ungranted commands.
fn test_notes_capability_denied_without_grant() {
	perms := capabilities.new_permission_set()
	require_capability(perms, command_notes_save) or {
		assert err.msg().contains('capability denied')
		require_capability(perms, command_notes_list) or {
			assert err.msg().contains('capability denied')
			return
		}
		assert false, 'expected notes.list to be denied without grant'
	}
	assert false, 'expected notes.save to be denied without grant'
}
