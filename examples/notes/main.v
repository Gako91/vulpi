// Example notes is a small notes application example.
//
// It runs headless against vulpi.runtime's MockBackend by default, so
// it needs no display, window, or webview. The index.html frontend in
// this directory is for a live webview host and is not loaded here.
module main

import vulpi.capabilities
import vulpi.runtime

// command_notes_save is the runtime command name for saving a note.
const command_notes_save = 'notes.save'

// command_notes_list is the runtime command name for listing notes.
const command_notes_list = 'notes.list'

// notes_window is the window name capability checks are made for.
const notes_window = 'main'

// notes_origin is the origin capability checks are made for.
const notes_origin = 'file://'

// NotesStore is an in-memory store for notes, in save order.
// It is not persistent: notes are lost when the process exits.
pub struct NotesStore {
pub mut:
	// notes holds the saved note texts, in save order.
	notes []string
}

// save appends `text` as a note and returns `ok`.
// It returns an error when `text` is empty or only whitespace.
pub fn (mut s NotesStore) save(text string) !string {
	if text.trim_space() == '' {
		return error('vulpi.notes: note text must not be empty')
	}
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

// build_app creates the notes application on backend, grants only
// `notes.save` and `notes.list` for the notes window and origin, and
// registers both commands backed by a shared in-memory store.
pub fn build_app(mut backend runtime.MockBackend) !runtime.App {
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
	mut store := &NotesStore{}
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

// main is the program entry point. It runs headless on MockBackend:
// it saves two fixed notes, lists them, shuts down, and prints a
// deterministic summary line for CI.
fn main() {
	mut backend := runtime.MockBackend{}
	mut app := build_app(mut backend) or { panic(err) }
	app.run() or { panic(err) }
	app.dispatch_command(command_notes_save, 'First note') or { panic(err) }
	app.dispatch_command(command_notes_save, 'Second note') or { panic(err) }
	listed := app.dispatch_command(command_notes_list, '') or { panic(err) }
	notes := listed.split('\n')
	app.shutdown() or { panic(err) }
	println('notes: count=${notes.len} notes="${listed.replace('\n', '|')}" state=${app.state} created=${backend.created_count()} destroyed=${backend.destroyed_count()} (headless, no window opened)')
}
