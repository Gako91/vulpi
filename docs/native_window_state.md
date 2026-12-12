# Persistent window state

Use the optional native window geometry API from the trusted host.
Call `capture_window_bounds(view)` while the normal window is still
open (for example after a completed resize). Save the result using
`save_window_bounds(store, 'main', bounds)` with an app-owned
`storage.Store`. On the next launch, load it with
`load_window_bounds(store, 'main')` and call
`restore_window_bounds(view, bounds)` on the main UI thread.

Native restoration clamps geometry to the selected monitor's work
area. Linux GTK on Wayland restores size only; the compositor owns
position. X11 uses GTK window position and size, macOS uses NSWindow
frame coordinates, and Windows uses Win32 window rectangles. Do not
share the same snapshot across OSes or assume identical DPI units.

Capture rejects maximized, minimized or fullscreen windows where
supported. Save the last normal bounds before closing or maximizing.
This API intentionally does not install automatic shutdown hooks,
save maximized state, or modify WebView configuration/interface.
No IPC capability is automatically granted.

Headless tests validate and persist bounds. Live desktop verification:
move and resize a window, capture and save, restart and restore;
repeat with a disconnected monitor and with Wayland. Check that
closed views and invalid saved geometry return errors.
