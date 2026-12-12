// Example minimal is the smallest Vulpi application example.
//
// It runs headless against vulpi.runtime's MockBackend, so it needs
// no display, window, or webview.
module main

import vulpi.runtime

// build_app creates the minimal application on backend and registers
// its commands.
pub fn build_app(mut backend runtime.MockBackend) !runtime.App {
	mut app := runtime.new_app(runtime.AppConfig{
		name:   'Vulpi Minimal'
		title:  'Vulpi Minimal'
		width:  800
		height: 600
	}, backend)!
	app.register_command_handler('app.title', fn (arg string) !string {
		return 'Vulpi Minimal'
	})!
	return app
}

// main is the program entry point.
fn main() {
	mut backend := runtime.MockBackend{}
	mut app := build_app(mut backend) or { panic(err) }
	app.run() or { panic(err) }
	title := app.dispatch_command('app.title', '') or { panic(err) }
	app.shutdown() or { panic(err) }
	println('minimal: title="${title}" state=${app.state} created=${backend.created_count()} destroyed=${backend.destroyed_count()} (headless, no window opened)')
}
