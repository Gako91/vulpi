module sql

import os

fn test_sql_bound_text_round_trip() {
	mut db := connect(':memory:')!
	defer { db.close() or { panic(err) } }
	db.execute('CREATE TABLE notes (body TEXT NOT NULL)', [])!
	assert db.execute('INSERT INTO notes (body) VALUES (?)', ["O'Brien"])! == 1
	rows := db.query('SELECT body FROM notes WHERE body = ?', ["O'Brien"])!
	assert rows.len == 1
	assert rows[0].vals == ["O'Brien"]
}

fn test_sql_persistence() {
	path := os.join_path(os.temp_dir(), 'vulpi-sql-${os.getpid()}.sqlite')
	defer { os.rm(path) or {} }
	mut db := connect(path)!
	db.execute('CREATE TABLE entries (value TEXT)', [])!
	db.execute('INSERT INTO entries VALUES (?)', ['saved'])!
	db.close()!
	mut reopened := connect(path)!
	defer { reopened.close() or { panic(err) } }
	rows := reopened.query('SELECT value FROM entries', [])!
	assert rows[0].vals == ['saved']
}

fn test_sql_closed_handle_rejected() {
	mut db := connect(':memory:')!
	db.close()!
	db.close()!
	db.query('SELECT 1', []) or {
		assert err.msg().contains('closed')
		return
	}
	assert false
}

fn test_sql_relative_path_rejected() {
	connect('relative.sqlite') or {
		assert err.msg().contains('absolute')
		return
	}
	assert false
}

fn test_sql_transaction_rollback() {
	mut db := connect(':memory:')!
	defer { db.close() or { panic(err) } }
	db.execute('CREATE TABLE entries (value TEXT)', [])!
	db.execute('BEGIN', [])!
	db.execute('INSERT INTO entries VALUES (?)', ['discard'])!
	db.execute('ROLLBACK', [])!
	assert db.query('SELECT value FROM entries', [])!.len == 0
}
