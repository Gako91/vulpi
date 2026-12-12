# cmd/vulpi

Entry point for the `vulpi` command, written in pure V. The `doctor`, `build`, `dev`, and `check` commands execute external
programs via `os.exec` argument arrays (never shell strings); `info`,
`capabilities`, and `help` print static framework information.

## Build

```bash
v cmd/vulpi -o /tmp/vulpi
```

On this machine, follow the local V resource rule in `AGENTS.md`
(check `pgrep -a -x v`, one V command at a time, `VJOBS=1` under a
2 GiB `systemd-run --user --scope`).

## Commands

```text
vulpi doctor [--json]   Check v version, pkg-config gtk+-3.0 and
                        webkit2gtk-4.1, and DISPLAY. Exit 1 if any
                        check fails. --json prints one JSON object.
vulpi info              Framework, license, and system-webview facts.
vulpi capabilities      Deny-by-default capability policy.
vulpi help              Usage text (also -h / --help / no arguments).
vulpi build [path] [--json]
                        Validate v.mod and a main entry point in the
                        project (default: current directory), then run
                        `v -o target/release/<name> .` in that directory.
                        <name> comes from v.mod, sanitized to an
                        identifier-safe name. --json prints a result object.
vulpi dev [path] [--json]
                        Build as above, then run ./target/release/<name>.
                        --json prints the plan only and does not build
                        or run the binary (no GUI is started).
vulpi bundle [path] [--json]
                        Bundle a built project into target/bundle/
                        (binary + desktop entry + optional icon from
                        assets/icon.*). Requires target/release/<name>
                        to exist (run `vulpi build` first); it does not
                        build. --json prints the plan only, writes nothing.
vulpi check [path] [--json]
                        Run `v fmt -verify .` then `v test .` in the
                        project. --json prints a result object after the run.
vulpi inspect [path] [--json]
                        Print project name/version, granted capabilities
                        from the project config (none = deny-by-default),
                        the bundle plan summary, and the platform webview
                        backend. --json prints one JSON object. Writes
                        nothing; outside a project it exits nonzero.
```

Missing project directories, missing `v.mod`, and missing main entry
points (`main.v` or a `.v` file declaring `fn main`) fail with exit 1.

Unknown commands or flags exit with code 2 and print usage to stderr.

## Tests

```bash
v test cmd/vulpi/
```

`cli.v` keeps argument parsing (`parse_args`) separate from dispatch
so `cli_test.v` can cover it without running external commands.
