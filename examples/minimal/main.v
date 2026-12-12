// Example minimal is the smallest Vulpi application example.
//
// It runs headless against a mock backend that mirrors the intended
// vulpi.runtime lifecycle, so it needs no display, window, or webview.
module main

// MockBackend is a headless backend that prints each lifecycle step.
//
// It stands in for vulpi.runtime's backend until that module provides
// its own MockBackend; the method sequence mirrors the runtime contract.
pub struct MockBackend {
pub mut:
	// events records lifecycle events in order.
	events []string
}

// log records an event and prints it to stdout.
fn (mut b MockBackend) log(event string) {
	b.events << event
	println('[mock] ${event}')
}

// create_window records and prints window creation.
pub fn (mut b MockBackend) create_window(title string, width int, height int) {
	b.log('window.create title="${title}" width=${width} height=${height}')
}

// create_webview records and prints webview creation.
pub fn (mut b MockBackend) create_webview() {
	b.log('webview.create backend=system (Linux WebKitGTK 4.1, macOS WKWebView, Windows WebView2)')
}

// load_html records and prints loading inline HTML into the webview.
pub fn (mut b MockBackend) load_html(html string) {
	b.log('webview.load_html bytes=${html.len}')
}

// show records and prints showing the window.
pub fn (mut b MockBackend) show() {
	b.log('window.show')
}

// run records and prints entering and leaving the runtime event loop.
pub fn (mut b MockBackend) run() {
	b.log('runtime.run event_loop=start')
	b.log('runtime.run event_loop=stop')
}

// close records and prints teardown in reverse creation order.
pub fn (mut b MockBackend) close() {
	b.log('webview.destroy')
	b.log('window.destroy')
	b.log('runtime.shutdown')
}

// run_app runs the minimal application lifecycle against a backend.
pub fn run_app(mut backend MockBackend) []string {
	backend.log('runtime.init')
	backend.create_window('Vulpi Minimal', 800, 600)
	backend.create_webview()
	backend.load_html('<!doctype html><title>Vulpi Minimal</title><h1>Hello from Vulpi</h1>')
	backend.show()
	backend.run()
	backend.close()
	return backend.events.clone()
}

// main is the program entry point.
fn main() {
	mut backend := MockBackend{}
	events := run_app(mut backend)
	println('minimal: completed ${events.len} lifecycle events (headless, no window opened)')
}
