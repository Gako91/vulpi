# Secure storage

Trusted host code may instantiate `webview.CredentialStore` with its
stable app identifier and call `set(key, value)`, `get(key)` or
`delete(key)` for app-owned credentials. Secrets are UTF-8 strings
up to 2048 bytes. Missing entries are distinct from vault errors.

The backends use Windows Credential Manager, macOS Keychain Services,
and Linux libsecret with the desktop Secret Service. Linux requires
the libsecret runtime and an unlocked or unlockable secret service.
Native vault failures return errors; there is no plaintext fallback.
OS vaults handle encryption at rest according to their policies.

On Android, each secret is encrypted with AES-256-GCM under a key that
is generated inside the Android Keystore (alias `vulpi.credential.<app_id>`)
and never leaves it. Only the IV and ciphertext are stored, in the app's
private `vulpi_credentials` SharedPreferences; the `app_id/key` entry name
is bound as associated data. An entry that no longer decrypts (key
invalidated, data altered) is deleted and reported missing, so the app
falls back to signing in again. The calls go through JNI from any thread
and need the activity to be running. iOS is not supported yet.

The namespace avoids accidental collisions, not isolation from other
same-user software. Keep secrets out of logs and frontend IPC.
Only the temporary native result buffer is wiped; V strings and OS
buffers are not guaranteed to be wiped. No vault enumeration is offered.

The headless tests exercise validation only. Live tests should use a
throwaway namespace to verify create, replace, retrieve and delete,
missing credentials and locked or unavailable vault behavior.
