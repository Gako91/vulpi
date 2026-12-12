# SQLite plugin

Use `vulpi.plugins.sql` from trusted V host code. Open an absolute,
app-owned database path or `:memory:` with `connect`, call
`execute(statement, params)` for writes and `query(statement, params)`
for rows, then `close()`. Use positional question-mark placeholders
and pass values separately. Transactions use BEGIN, COMMIT and ROLLBACK.

The plugin uses V's standard-library db.sqlite driver, with the pinned
V toolchain's SQLite amalgamation on Windows when a system development
library is unavailable. On Linux install the SQLite development
library; on macOS the SDK provides SQLite.

Statements must be trusted host constants, not frontend input. If
exposed through IPC, register separate capability-gated commands for
specific operations and bind untrusted values as parameters. No SQL
command or database permission is automatically granted.

This initial interface returns text rows (NULL and empty text are
indistinguishable), does not implement binary binding, and requires
the host to serialize access, limit query results and protect the
database directory. It is not a SQL sandbox.

Tests exercise bound text, persistence, transaction rollback, invalid
paths and closed connections.
