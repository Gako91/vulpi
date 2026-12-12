# Native global shortcuts

Register an explicit host-owned shortcut and handle only its
activation. No raw keystrokes, hooks, input monitoring or automatic
frontend capabilities are exposed.

```v ignore
import vulpi.webview

fn main() {
	mut shortcut := webview.register_global_shortcut(webview.ShortcutOptions{
		id:          'show_window'
		description: 'Show window'
		key:         'K'
		ctrl:        true
		shift:       true
	}) or { panic(err) }
	// In a desktop app retain this handle and use a UI-thread timer.
	println(shortcut.state() or { panic(err) })
	if shortcut.take_activation() or { panic(err) } {
		println('Show window')
	}
	shortcut.close()
}
```

Use unique stable IDs and human-readable descriptions. Supported keys
are A-Z, 0-9 and F1-F11, with at least Control, Alt or Meta. Meta
means Command on macOS, Super on Linux and Windows on Windows.
Shift may be combined with other modifiers. Reserved or conflicting
combinations may be rejected by the OS.

Keep the owner UI thread and event loop alive. Poll `state()` and
`take_activation()` from a host UI timer; activation is coalesced
rather than queued indefinitely. Close handles on shutdown, do not
copy them, and never register shortcuts without clear user intent.

## Backends and limitations

- Linux: XDG GlobalShortcuts portal via the session bus. Registration
  starts pending and can require the user's approval; the desktop may
  change the suggested trigger. A desktop with GlobalShortcuts portal
  support is required on both X11 and Wayland; no raw X11 fallback or
  Wayland permission bypass is included. A private connection and
  context receive only the portal's registered shortcut signals.
  Polling state dispatches portal responses; closing the connection
  ends the session, including pending consent.
- macOS: Carbon RegisterEventHotKey, with explicit unregister and an
  application event handler for the registered hotkey only. Letter
  and digit keycodes use ANSI physical positions, so non-US keyboard
  layouts can differ. The native app event loop must be running.
- Windows: RegisterHotKey and a message-only window. Receives
  WM_HOTKEY for the registered combo; uses MOD_NOREPEAT. Reserved
  OS shortcuts can fail. No low-level keyboard hook is installed.

An unavailable backend or immediate registration failure returns a
typed error. A pending Linux registration can later fail if denied,
unbound or closed. The initial API has no automatic webview event
delivery: the trusted host decides how to handle the activation.

## Verification

Headless tests cover key validation, modifier flags and handle
lifecycle. Desktop smoke tests should register a spare combination,
switch focus to another application and verify one activation,
verify a conflict or portal denial, then close and confirm the
shortcut is released. Test Linux with supported X11 and Wayland
portal backends. An unsupported portal must fail rather than falling
back to unrestricted input monitoring.

Native API references:
[XDG GlobalShortcuts](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.GlobalShortcuts.html),
[Shortcut syntax](https://specifications.freedesktop.org/shortcuts/latest/),
[Win32 RegisterHotKey](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-registerhotkey).
