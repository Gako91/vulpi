# Native text clipboard

The trusted host can write and read UTF-8 plain text using the system
clipboard:

```v ignore
import vulpi.webview

fn main() {
	webview.write_clipboard_text('Hello from Vulpi') or { panic(err) }
	result := webview.read_clipboard_text() or { panic(err) }
	if result.has_text {
		println(result.text)
	}
}
```

Call on the main UI thread of a live desktop application. Missing text
is distinct from empty text. Busy or unavailable clipboards can return
errors; reads and writes are limited to 16 MiB of UTF-8 text. Embedded
NUL is rejected on writes. Clipboard formats other than plain text are
not supported.

Linux uses GTK's CLIPBOARD selection (not PRIMARY). Clipboard persistence
after exit depends on the compositor/clipboard manager. Keep the GUI
event loop running so other applications can request the data. macOS
uses NSPasteboard, and Windows uses CF_UNICODETEXT and transfers
ownership of the memory handle to the OS.

These are host APIs, not new bridge commands. Clipboard reads can
expose private information; do not grant a page broad clipboard access.
Use separate, narrowly scoped capabilities for any app-defined IPC
read or write, and never continuously poll the clipboard.

Tests cover validation and missing versus empty text without touching
the user's actual clipboard. On a desktop, verify Unicode and multiline
text round-trips with another application, empty text, nontext data,
busy clipboard errors, and behavior after the application closes.
