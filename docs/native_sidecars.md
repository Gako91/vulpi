# Native sidecars

The trusted V host may register a fixed, application-owned executable
and its literal arguments with `vulpi.plugins.sidecar.Registry`, then
invoke it by name using `run(name)`. The executable is resolved to an
absolute path at registration. The host must protect the installed
executable against replacement. Only native EXE files are accepted on
Windows; do not register interpreters or untrusted programs.

The V standard library process API starts the executable directly,
without a shell command string. It inherits standard streams and
returns the exit code after waiting. Run it outside the GUI thread.
The host controls the command and all arguments, not the frontend.
There is no default IPC adapter, shell interpreter, PATH search,
arbitrary argument override or automatic capability grant. Register
only explicit, user-authorized app actions through the capability
router if exposing a sidecar to a page.

This initial implementation supports synchronous invocation, not
stream capture, cancellation or packaging of sidecar binaries.
The unit tests exercise registry validation and denial by default.
To smoke-test on Linux, macOS and Windows, register a trusted local
test executable that exits with a known code; check success, nonzero
exit and missing-executable errors.
