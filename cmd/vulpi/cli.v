// Command vulpi is the Vulpi command entry point.
module main

// ParsedArgs is the parsed command-line invocation for the vulpi command.
pub struct ParsedArgs {
pub:
	// command is the subcommand name: doctor, info, capabilities, or help.
	command string
	// json requests machine-readable output where the subcommand supports it.
	json bool
}

// parse_args parses arguments after the program name into a ParsedArgs.
//
// It accepts no arguments (help), a subcommand, and the --json flag in any
// position. Unknown commands and unknown flags are errors.
pub fn parse_args(args []string) !ParsedArgs {
	mut command := ''
	mut json := false
	for arg in args {
		match arg {
			'--json' {
				json = true
			}
			'--help', '-h' {
				if command != '' {
					return error('unexpected argument: ${arg}')
				}
				command = 'help'
			}
			'doctor', 'info', 'capabilities', 'help' {
				if command != '' {
					return error('unexpected argument: ${arg}')
				}
				command = arg
			}
			else {
				if arg.starts_with('-') {
					return error('unknown flag: ${arg}')
				}
				return error('unknown command: ${arg}')
			}
		}
	}
	if command == '' {
		command = 'help'
	}
	return ParsedArgs{
		command: command
		json:    json
	}
}

// help_text returns the usage text for the vulpi command.
pub fn help_text() string {
	return 'vulpi - Vulpi application framework CLI\n' +
		'\nUsage:\n  vulpi <command> [flags]\n' +
		'\nCommands:\n' +
		'  doctor        Check the local toolchain and display environment\n' +
		'  info          Print framework information\n' +
		'  capabilities  Print the deny-by-default capability policy\n' +
		'  help          Print this help text\n' +
		'\nFlags:\n' +
		'  --json        Print machine-readable JSON (doctor)\n' +
		'  -h, --help    Print this help text\n'
}

// info_text returns framework information for the info command.
pub fn info_text() string {
	return 'name: vulpi\n' +
		'version: 0.0.0\n' +
		'license: MIT\n' +
		'language: V (no Rust or Go core)\n' +
		'maturity: not released (core skeleton)\n' +
		'webview.linux: WebKitGTK 4.1 (system)\n' +
		'webview.macos: WKWebView (system)\n' +
		'webview.windows: WebView2 (system)\n' +
		'capabilities: deny-by-default\n' +
		'ipc: typed\n'
}

// capabilities_text returns the deny-by-default capability policy.
pub fn capabilities_text() string {
	return 'policy: deny-by-default\n' +
		'rule: an application receives no native capability unless it explicitly declares and is granted one\n' +
		'\ncapabilities (all denied unless declared and granted):\n' +
		'  filesystem    denied\n' +
		'  network       denied\n' +
		'  shell         denied\n' +
		'  clipboard     denied\n' +
		'  notifications denied\n' +
		'  environment   denied\n'
}

// run_cli dispatches a parsed invocation and returns a process exit code.
pub fn run_cli(argv []string) int {
	args := if argv.len > 1 { argv[1..] } else { []string{} }
	parsed := parse_args(args) or {
		eprintln('error: ${err.msg()}')
		eprintln(help_text())
		return 2
	}
	match parsed.command {
		'help' {
			print(help_text())
			return 0
		}
		'info' {
			print(info_text())
			return 0
		}
		'capabilities' {
			print(capabilities_text())
			return 0
		}
		'doctor' {
			checks := run_doctor()
			if parsed.json {
				println(doctor_json(checks))
			} else {
				print(doctor_text(checks))
			}
			for check in checks {
				if !check.ok {
					return 1
				}
			}
			return 0
		}
		else {
			eprintln('error: unknown command: ${parsed.command}')
			return 2
		}
	}
}
