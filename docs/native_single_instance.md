# Single instance

Call `webview.claim_instance('com.example.app')` at application startup,
before creating windows. A successful result with acquired=false means
another instance already holds the guard: return normally instead of
opening a duplicate window. Native failures are errors rather than
being interpreted as contention.

Keep the acquired guard alive until application shutdown, then call
`guard.close()`. Do not copy an acquired guard. The kernel also
releases the lock when the process terminates.

Linux and macOS use a nonblocking advisory file lock in a per-user
private directory under /tmp. Lock files are intentionally retained
between launches to prevent split-inode races. The directory and lock
file must be owned by the current user and not accessible by others.
Do not remove them while an app is running. Windows uses a named
kernel mutex scoped to the local session; a live handle represents the
claim. Neither mechanism protects against deliberate interference by
other programs running as the same user.

This initial API prevents duplicate cooperating instances; it does
not activate the existing window or forward launch arguments or deep
links. There is no automatic IPC permission.

Tests verify exclusion, release, idempotent close and identifier
validation. Smoke-test by running two copies of an installed test app,
then terminating the first and checking that a new launch succeeds.
