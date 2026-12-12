# Deep links

Declare an application-owned custom scheme and exact callback authority
with `webview.DeepLinkRoute`. On Linux and Windows call
`route.startup_links()` on launch; on macOS call
`open_deep_link_inbox()` before entering the application event loop,
then periodically call `inbox.take(route)` on the main thread. Close
the inbox on shutdown. A delivery with found=false indicates no matching URL.
The raw URL is delivered only to the host.

Register the scheme as part of the app installer, with the user's
consent. The application does not silently change system associations:

- Linux: desktop entry with `MimeType=x-scheme-handler/myapp;` and
  an Exec line for the installed binary accepting the URL via %u.
  The user's desktop selects the default handler.
- macOS: CFBundleURLTypes / CFBundleURLSchemes in the signed app's
  Info.plist; Launch Services delivers kAEGetURL Apple events.
- Windows: per-user application protocol registration with URL
  Protocol and a properly quoted open command taking one URL argument.

The initial API handles Linux and Windows launch arguments and macOS
live URL events. It does not install protocol associations, forward
URLs between running processes or implement single-instance activation.
There is no automatic IPC exposure or browser navigation.

Custom scheme delivery does not authenticate the sender. OAuth clients
must independently verify the exact callback path, single-use state,
PKCE and the authorization server's response. Do not log tokens or
forward raw callback URLs to an untrusted page.

Tests verify scheme/authority matching and rejection. Desktop smoke
tests require an installed test app registered for its own scheme.
