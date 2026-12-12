# System tray example (Linux)

This native V example uses the existing GTK 3/WebKitGTK backend and
requires no extra libraries. It is an opt-in desktop background app,
not a service, autostart entry, or web-accessible IPC command.

From the repository root, in a graphical Linux session:

```sh
v run examples/tray/
```

Use a desktop that provides a legacy XEmbed system tray, for example
Xfce with its notification area enabled. GTK 3's deprecated GtkStatusIcon
is used here because it is already available in Vulpi's GTK dependency.
Some GNOME/Wayland desktops do not expose such a host; StatusNotifierItem
and AppIndicator support are not implemented in this change.

## Manual acceptance checklist (not yet executed)

1. Launch the example; verify the window and the application status icon
   appear. Hover over the icon to see the tooltip.
2. Close the window using its title-bar close button. The window should
   hide without stopping the process, provided the icon is embedded.
3. Click the icon or right-click and choose **Show**. The same window
   should return. Repeat several times.
4. While hidden, stop/remove the tray host. The window should become
   visible again, rather than leaving an inaccessible background process.
5. Right-click the tray icon and choose **Quit**. The process and icon
   should exit cleanly.
6. Launch without a compatible tray host: the window must remain usable;
   closing it should exit normally. With DISPLAY and WAYLAND_DISPLAY
   unset, creation must fail with the existing typed NoDisplayError.
7. Supply a nonexistent theme icon in TrayConfig: run_with_tray should
   return BackendError without consuming the view; close it normally.

The main application explicitly calls `webview.run_with_tray` on the
main thread instead of the ordinary GTK event loop. The same view and
bridge survive a hide/restore cycle. The tray is not registered with the
IPC router, so web content receives no additional native privileges.
An ordinary application that does not call this API is unchanged.

macOS and Windows return UnsupportedError for this API; they do not yet
have native tray implementations.
