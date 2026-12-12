# Native file dialogs

Use the trusted V host API from `vulpi.webview` on the main desktop UI
thread, outside a WebView2 script-message callback:

```v ignore
import vulpi.webview

fn main() {
	result := webview.pick_path(webview.DialogOptions{
		kind:  .open_file
		title: 'Choose a document'
	}) or { panic(err) }
	if !result.cancelled {
		println(result.path)
	}
}
```

Use `.save_file` to choose a destination (with overwrite confirmation)
or `.folder` to choose a directory. A cancelled dialog is not an error.
Results are single local filesystem paths; no file is opened or created.
Non-UTF-8 paths that cannot be represented as UTF-8 fail explicitly.
No capability is granted to a web page: register a narrowly scoped,
explicitly authorized host command if an application needs IPC. Picking
a path does not extend the filesystem plugin's scope.

Native backends: GTK 3 file chooser on Linux (including Wayland), Cocoa
NSOpenPanel/NSSavePanel on macOS, and COM IFileDialog on Windows.
No new third-party dependency. Modal use assumes an interactive desktop
session; the host must not invoke a modal dialog from a WebView2 callback.

Headless tests cover validation and ABI enum values. On each desktop,
manually verify open, save, folder, Unicode filenames, overwrite
confirmation, cancel, and failure without a usable GUI. Multiple
selection and file filters are intentionally not included in this API.
