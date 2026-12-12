// Module sql provides local SQLite connections to trusted V host code.
module sql

import db.sqlite
import os

// Database owns one SQLite connection. Use a single thread and do not copy it.
@[heap]
pub struct Database {
mut:
	conn sqlite.DB
	open bool
}

// connect opens a host-selected absolute database path or :memory:.
// The application is responsible for protecting its database directory.
pub fn connect(path string) !&Database {
	if path == '' || path.contains('\0') || (path != ':memory:' && !os.is_abs_path(path)) {
		return error('sql: expected an absolute database path or :memory:')
	}
	mut conn := sqlite.connect(path)!
	if conn.busy_timeout(5000) != sqlite.sqlite_ok {
		conn.close() or {}
		return error('sql: could not configure busy timeout')
	}
	conn.exec('PRAGMA foreign_keys = ON') or {
		conn.close() or {}
		return err
	}
	return &Database{
		conn: conn
		open: true
	}
}

// query runs a trusted single SQL statement using positional text parameters.
// Rows and column names are returned by the V SQLite driver. NULL and
// empty text are indistinguishable in this initial text-only API.
pub fn (db &Database) query(statement string, params []string) ![]sqlite.Row {
	if !db.open {
		return error('sql: database is closed')
	}
	if statement.trim_space() == '' || statement.contains('\0') {
		return error('sql: invalid statement')
	}
	for param in params {
		if param.contains('\0') {
			return error('sql: embedded NUL is not supported in text parameters')
		}
	}
	return db.conn.exec_param_many(statement, params)
}

// execute runs a trusted SQL statement and returns the changed row count.
pub fn (db &Database) execute(statement string, params []string) !int {
	db.query(statement, params)!
	return db.conn.get_affected_rows_count()
}

// close closes the connection; subsequent calls are harmless.
pub fn (mut db Database) close() ! {
	if !db.open {
		return
	}
	db.conn.close()!
	db.open = false
}
