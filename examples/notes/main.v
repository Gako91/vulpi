// Example notes is a small notes application example.
//
// It runs headless against vulpi.runtime's MockBackend by default, so
// it needs no display, window, or webview. The index.html frontend in
// this directory is for a live webview host and is not loaded here.
module main

import os
import vulpi.capabilities
import vulpi.plugins.storage
import vulpi.runtime

// command_notes_save is the runtime command name for saving a note.
const command_notes_save = 'notes.save'

// command_notes_list is the runtime command name for listing notes.
const command_notes_list = 'notes.list'

// notes_window is the window name capability checks are made for.
const notes_window = 'main'

// notes_origin is the origin capability checks are made for.
const notes_origin = 'file://'

// count_key is the storage key holding the number of saved notes.
const count_key = 'count'

// NotesStore is a persistent store for notes, in save order.
//
// Justification: vulpi.plugins.storage is a file-backed key-value
// store (one JSON file per key inside a root directory, values survive
// process restarts, keys confined to a single safe segment), so it
// fits notes directly with no new file format: note i is stored under
// key `note-<i>` and the ordered count under `count`. The note file
// is written before the count, so an interrupted save can only leave
// an uncounted orphan, never a counted missing note. Ordering beyond
// the saved count, indexing, search, and deletion are out of scope.
pub struct NotesStore {
pub mut:
	// notes holds the saved note texts, in save order.
	notes []string
mut:
	// backing is the storage-plugin store notes persist through.
	backing storage.Store
}

// new_notes_store returns a heap NotesStore persisted under
// `data_dir`, loading any notes a previous store wrote to the same
// directory.
// It returns an error when `data_dir` is empty or stored data is bad.
pub fn new_notes_store(data_dir string) !&NotesStore {
	backing := storage.new_store(data_dir)!
	mut store := &NotesStore{
		backing: backing
	}
	if backing.has(count_key) {
		saved := backing.get(count_key)!
		total := saved.int()
		if total < 0 || '${total}' != saved {
			return error('vulpi.notes: corrupt note count: "${saved}"')
		}
		for i in 1 .. total + 1 {
			store.notes << backing.get('note-${i}')!
		}
	}
	return store
}

// save appends `text` as a note, persists it through the storage
// plugin, and returns `ok`.
// It returns an error when `text` is empty or only whitespace, or
// when the backing write fails.
pub fn (mut s NotesStore) save(text string) !string {
	if text.trim_space() == '' {
		return error('vulpi.notes: note text must not be empty')
	}
	next := s.notes.len + 1
	s.backing.set('note-${next}', text)!
	s.backing.set(count_key, '${next}')!
	s.notes << text
	return 'ok'
}

// list returns the saved notes joined by a newline, or an empty
// string when no notes are saved.
pub fn (s NotesStore) list() string {
	return s.notes.join('\n')
}

// count returns how many notes are saved.
pub fn (s NotesStore) count() int {
	return s.notes.len
}

// require_capability returns an error unless `perms` allows `command`
// for the notes window and origin. This mirrors the deny-by-default
// check in vulpi.plugins.adapters: it grants nothing by itself, and a
// registered handler still fails when the check fails.
pub fn require_capability(perms capabilities.PermissionSet, command string) ! {
	if !perms.check(command, notes_window, notes_origin) {
		return error('vulpi.notes: capability denied for command "${command}"')
	}
}

// build_app creates the notes application on backend persisted under
// `data_dir`, grants only `notes.save` and `notes.list` for the notes
// window and origin, and registers both commands backed by a shared
// persistent store loaded from `data_dir`.
pub fn build_app(mut backend runtime.MockBackend, data_dir string) !runtime.App {
	mut app := runtime.new_app(runtime.AppConfig{
		name:   'Vulpi Notes'
		title:  'Vulpi Notes'
		width:  800
		height: 600
	}, backend)!
	mut perms := capabilities.new_permission_set()
	perms.grant(capabilities.Capability{
		window:  notes_window
		command: command_notes_save
		scopes:  [notes_origin]
	})
	perms.grant(capabilities.Capability{
		window:  notes_window
		command: command_notes_list
		scopes:  [notes_origin]
	})
	mut store := new_notes_store(data_dir)!
	app.register_command_handler(command_notes_save, fn [perms, store] (arg string) !string {
		require_capability(perms, command_notes_save)!
		return store.save(arg)!
	})!
	app.register_command_handler(command_notes_list, fn [perms, store] (arg string) !string {
		require_capability(perms, command_notes_list)!
		return store.list()
	})!
	return app
}

// default_data_dir returns the headless default data directory: a
// per-process directory under the system temp dir, never the repo
// tree. A real application would instead choose a stable per-user
// application data directory once (for example
// `$XDG_DATA_HOME/vulpi-notes` or `~/.local/share/vulpi-notes` on
// Linux, `~/Library/Application Support/Vulpi Notes` on macOS, or
// `%APPDATA%\Vulpi Notes` on Windows), create it, and pass that same
// path to build_app on every launch so notes survive restarts.
pub fn default_data_dir() string {
	return os.join_path(os.temp_dir(), 'vulpi-notes-${os.getpid()}')
}

// resolve_data_dir returns $VULPI_NOTES_DATA_DIR when set (a real app
// keeping one stable directory), else a fresh default_data_dir.
fn resolve_data_dir() string {
	configured := os.getenv('VULPI_NOTES_DATA_DIR')
	if configured != '' {
		return configured
	}
	data_dir := default_data_dir()
	os.rmdir_all(data_dir) or {}
	return data_dir
}

// count_notes returns how many notes a `\n`-joined listing holds.
fn count_notes(listed string) int {
	if listed == '' {
		return 0
	}
	return listed.split('\n').len
}

// main is the program entry point. It runs headless on MockBackend:
// it saves two fixed notes, lists them, shuts down, then simulates a
// restart by constructing a fresh backend, app, and store over the
// same data directory, lists again, and prints a deterministic
// summary line proving the notes persisted.
fn main() {
	data_dir := resolve_data_dir()
	mut backend := runtime.MockBackend{}
	mut app := build_app(mut backend, data_dir) or { panic(err) }
	app.run() or { panic(err) }
	app.dispatch_command(command_notes_save, 'First note') or { panic(err) }
	app.dispatch_command(command_notes_save, 'Second note') or { panic(err) }
	listed := app.dispatch_command(command_notes_list, '') or { panic(err) }
	app.shutdown() or { panic(err) }
	mut restarted_backend := runtime.MockBackend{}
	mut restarted := build_app(mut restarted_backend, data_dir) or { panic(err) }
	restarted.run() or { panic(err) }
	after := restarted.dispatch_command(command_notes_list, '') or { panic(err) }
	restarted.shutdown() or { panic(err) }
	println('notes: count=${count_notes(listed)} notes="${listed.replace('\n', '|')}" after_restart_count=${count_notes(after)} after_restart_notes="${after.replace('\n', '|')}" state=${restarted.state} created=${restarted_backend.created_count()} destroyed=${restarted_backend.destroyed_count()} (headless, no window opened, persistent via storage plugin)')
}
