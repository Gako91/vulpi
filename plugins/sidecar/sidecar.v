// Module sidecar runs explicitly configured application-owned executables.
module sidecar

import os

// Command describes one trusted, fixed executable and argument list.
pub struct Command {
pub:
	// name is the application-defined identifier, not a path.
	name string
	// executable is an absolute path to a native executable.
	executable string
	// args are literal arguments configured by the host.
	args []string
}

// Registry stores the application's explicitly permitted sidecars.
pub struct Registry {
mut:
	commands map[string]Command
}

// register adds a fixed command; names cannot be overwritten.
pub fn (mut r Registry) register(cmd Command) ! {
	if cmd.name == '' || cmd.name.len > 64 || cmd.name in r.commands {
		return error('sidecar: invalid or duplicate command name')
	}
	for ch in cmd.name {
		if !((ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`) || (ch >= `0` && ch <= `9`) || ch == `_` || ch == `-`) {
			return error('sidecar: invalid command name')
		}
	}
	if cmd.executable.contains('\0') || !os.is_abs_path(cmd.executable)
		|| !os.is_file(cmd.executable) {
		return error('sidecar: executable must be an existing absolute file path')
	}
	$if windows {
		if !cmd.executable.to_lower().ends_with('.exe') {
			return error('sidecar: Windows sidecars must be native .exe files')
		}
	}
	if cmd.args.len > 128 {
		return error('sidecar: too many arguments')
	}
	for arg in cmd.args {
		if arg.contains('\0') || arg.len > 8192 {
			return error('sidecar: invalid argument')
		}
	}
	r.commands[cmd.name] = Command{
		name:       cmd.name
		executable: os.real_path(cmd.executable)
		args:       cmd.args.clone()
	}
}

// run starts an allowlisted executable with its fixed literal arguments
// and waits for it to exit, inheriting the host's standard streams.
// Invoke on a worker thread if the executable might block the UI.
// A nonzero process exit code is returned as data, not a launch error.
pub fn (r Registry) run(name string) !int {
	cmd := r.commands[name] or { return error('sidecar: command not registered') }
	mut proc := os.new_process(cmd.executable)
	defer { proc.close() }
	proc.set_args(cmd.args.clone())
	proc.run()
	if proc.err != '' || proc.pid <= 0 {
		return error('sidecar: process launch failed')
	}
	proc.wait()
	if proc.err != '' {
		return error('sidecar: process wait failed')
	}
	return proc.code
}
