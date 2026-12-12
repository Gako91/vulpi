# Autostart

Use the trusted host `webview.Autostart` API with a stable app ID.
Show an explicit launch-at-login preference in the application's UI.
Read `state()` to display the registration and call
`set_enabled(true)` or `set_enabled(false)` only after the user
changes that preference. Never enable it automatically.

Linux uses the user's XDG Autostart desktop entry; Windows uses a
current-user startup registration for the current executable. Both
refuse to replace or remove a different registration. macOS 13+
uses SMAppService for the bundled app, requires the matching bundle
identifier, and can report requires_approval. The OS and user remain
in control; registration is not a guarantee of launch.

This API does not accept a command or alternate executable, add
elevation, or create an implicit frontend capability. Use only a
stable installed executable; an update that moves the binary can
require manually removing the old registration. Linux paths with
desktop-entry-special characters are deliberately rejected.

Headless tests validate app identifiers without altering startup
settings. Live smoke testing requires an explicitly consenting test
user: enable, inspect the native settings, disable, and check that
only the test app's entry changed.
