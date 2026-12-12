# Native desktop notifications

The trusted V host can submit plain-text desktop notifications using
`vulpi.webview`:

```v ignore
import vulpi.webview

fn main() {
	mut ticket := webview.show_notification(webview.NotificationOptions{
		title: 'Vulpi'
		body:  'Your document was saved.'
	}) or { panic(err) }
	// In a real desktop app keep the ticket while the UI loop runs.
	println(ticket.state() or { panic(err) })
	ticket.close()
}
```

Call on the main UI thread. In a running app, retain the ticket and
check its state periodically: pending, submitted or failed. Submitted
means the request was accepted, not that the user saw it. Close the
ticket on shutdown (do not copy it). No implicit webview IPC command
or capability is granted.

- Linux: freedesktop Notifications D-Bus service on the session bus,
  using GIO; works with X11 or Wayland desktop notification services.
  Service unavailability returns an error. The body is escaped as text.
- macOS: UserNotifications framework, with asynchronous permission
  request and submission. Requires a bundled macOS .app with a bundle
  identifier. Permission denial or submission failure sets failed.
  The system may suppress banners while the application is foreground.
- Windows: Shell_NotifyIcon balloon notification, not a modern
  WinRT toast. Uses a temporary notification-area icon, removed on
  dismissal, timeout, ticket close or shutdown. Keep the ticket and
  the Win32 message loop alive; the fallback timer removes the icon
  after 30 seconds. Text exceeding the Windows UTF-16 buffer limits
  is rejected, not truncated.

The user's OS notification settings, quiet hours and desktop shell
remain authoritative. No actions, schedules, rich content, custom
icons or persistent notification history API are included. Closing a
pending macOS ticket does not cancel its in-flight authorization or
submission request.

Headless tests cover validation and closed-ticket behavior. For
desktop smoke testing, submit a short Unicode message on each OS,
check the resulting state, verify denial/unavailable service behavior,
and on Windows verify that the temporary icon disappears.

Native API references: [freedesktop notification specification](
https://specifications.freedesktop.org/notification/latest/),
[Apple UserNotifications](https://developer.apple.com/documentation/usernotifications),
[Windows Shell_NotifyIcon](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shell_notifyiconw).
