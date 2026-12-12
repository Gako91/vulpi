# Native menus

The `vulpi.webview.WebView` API adds native application menus and
context menus for Linux (GTK 3), macOS (Cocoa) and Windows (Win32).
No additional dependency is needed.

## Application menu

```v ignore
import vulpi.webview

fn main() {
	view := webview.create(webview.Config{ url: 'about:blank' }) or { panic(err) }
	view.set_menu([
		webview.MenuItem{
			kind: .submenu
			label: 'File'
			children: [
				webview.MenuItem{ id: 'open', label: 'Open' },
				webview.MenuItem{ kind: .separator },
				webview.MenuItem{ id: 'save', label: 'Save', enabled: false },
			]
		},
	]) or { panic(err) }
	// Enter the backend's existing run loop and close as in bridge-probe.
}
```

Application roots must be submenus. Submenus may contain actions,
separators and further submenus. Action ids must be nonempty and
unique within a tree. Call `set_menu` again to update the tree or pass
`[]webview.MenuItem{}` to remove it. On macOS this is the global
application menu (last installation wins); on Windows and Linux it is
a window menu bar.

## Context menu

Call `view.show_context_menu([webview.MenuItem{ id: 'copy', label: 'Copy' }])`
from the UI thread to request a native popup at the current pointer.
This is separate from the system webview's built-in context menu.
A page that opens a custom popup should suppress its default
`contextmenu` event and invoke an explicitly registered and granted
IPC command implemented by the host. No IPC command or capability is
granted automatically. On Wayland, popup positioning and grabs depend
on the compositor and current input event.

Both methods return a typed error for invalid trees, closed views
or native setup failure. Dismissal is not an error. Popup selection
is asynchronous; Windows and macOS defer tracking to the native
event loop.

## Selection events

Register a listener after the injected bridge is available:

```js
const unlisten = window.__vulpi__.listen('menu:action', id => {
  console.log('Selected:', id);
});
// Call unlisten() when no longer needed.
```

The payload is the selected action's id, JSON-encoded by V. Disabled
items, separators, submenus and dismissal emit no event. Events go to
the current page of the owning webview. They are UI notifications,
not proof of native user interaction: page code can emit local events
too. Privileged actions must still use the capability-gated IPC router.

## Verification

`v test webview/` covers validation, flattening and payload encoding.
For live desktop verification, use the bridge-probe lifecycle and
install a menu, then exercise nested items, disabled items, selection,
popup dismissal, replacement, clearing and closing on each OS.
On Linux, test X11 and Wayland separately.

Keyboard shortcuts, standard platform roles, and checked/radio items
are not included in this initial API.
