// Command vulpi is the Vulpi command entry point.
module main

import os

// ParsedArgs is the parsed command-line invocation for the vulpi command.
pub struct ParsedArgs {
pub:
	// command is the subcommand name: doctor, info, capabilities, build,
	// dev, check, bundle, completion, inspect, or help.
	command string
	// json requests machine-readable output where the subcommand supports it.
	json bool
	// path is the optional project directory for build, dev, check,
	// bundle, and inspect.
	// It defaults to the current directory.
	path string = '.'
	// format is the optional bundle format: '' or 'bundle' for the
	// default bundle, or 'deb' for a Debian package. It is only valid
	// with the bundle command.
	format string
	// shell is the shell for completion: 'bash' or 'zsh'. It is only
	// valid with the completion command.
	shell string
}

// parse_args parses arguments after the program name into a ParsedArgs.
//
// It accepts no arguments (help), a subcommand, and the --json flag in any
// position. Build, dev, check, and bundle also accept one optional project path.
// Bundle also accepts --format <bundle|deb> (or --format=<bundle|deb>).
// Completion accepts one shell argument: bash or zsh.
// Unknown commands and unknown flags are errors.
pub fn parse_args(args []string) !ParsedArgs {
	mut command := ''
	mut json := false
	mut path := '.'
	mut has_path := false
	mut format := ''
	mut shell := ''
	mut i := 0
	for i < args.len {
		arg := args[i]
		i++
		if arg.starts_with('--format=') {
			if format != '' {
				return error('unexpected argument: ${arg}')
			}
			format = arg['--format='.len..]
			if format !in ['bundle', 'deb'] {
				return error('unknown format: ${format} (want bundle or deb)')
			}
			continue
		}
		match arg {
			'--json' {
				json = true
			}
			'--format' {
				if format != '' {
					return error('unexpected argument: ${arg}')
				}
				if i >= args.len {
					return error('--format requires a value (bundle or deb)')
				}
				format = args[i]
				i++
				if format !in ['bundle', 'deb'] {
					return error('unknown format: ${format} (want bundle or deb)')
				}
			}
			'--help', '-h' {
				if command != '' {
					return error('unexpected argument: ${arg}')
				}
				command = 'help'
			}
			'doctor', 'info', 'capabilities', 'help', 'build', 'dev', 'check', 'bundle',
			'completion', 'inspect' {
				if command != '' {
					return error('unexpected argument: ${arg}')
				}
				command = arg
			}
			else {
				if arg.starts_with('-') {
					return error('unknown flag: ${arg}')
				}
				if command in ['build', 'dev', 'check', 'bundle', 'inspect'] && !has_path {
					path = arg
					has_path = true
					continue
				}
				if command == 'completion' && shell == '' {
					if arg !in ['bash', 'zsh'] {
						return error('unknown shell: ${arg} (want bash or zsh: vulpi completion bash or vulpi completion zsh)')
					}
					shell = arg
					continue
				}
				if command == '' {
					return error('unknown command: ${arg}')
				}
				return error('unexpected argument: ${arg}')
			}
		}
	}
	if command == '' {
		command = 'help'
	}
	if format != '' && command != 'bundle' {
		return error('--format is only valid with bundle')
	}
	if command == 'completion' && shell == '' {
		return error('completion requires a shell (bash or zsh: vulpi completion bash or vulpi completion zsh)')
	}
	return ParsedArgs{
		command: command
		json:    json
		path:    path
		format:  format
		shell:   shell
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
		'  build [path]  Build a project to target/release/<name>\n' +
		'  dev [path]    Build a project, then run its binary\n' +
		'  check [path]  Verify formatting and run project tests\n' +
		'  bundle [path] Bundle a built project into target/bundle (run build first)\n' +
		'  bundle --format deb [path]  Build a .deb into target/package (Linux, run build first)\n' +
		'  completion <bash|zsh>  Print a shell completion script (no project required)\n' +
		'  inspect [path]  Print project name/version, granted capabilities, bundle plan, and webview backend\n' +
		'  help          Print this help text\n' +
		'\nFlags:\n' +
		'  --format <bundle|deb>  Bundle format for bundle (default bundle)\n' +
		'  --json        Print machine-readable JSON (doctor, build, dev, check, bundle, inspect); dev/bundle --json prints the plan only\n' +
		'  -h, --help    Print this help text\n'
}

// info_text returns framework information for the info command.
pub fn info_text() string {
	return 'name: vulpi\n' +
		'version: 0.13.0\n' +
		'license: MIT\n' +
		'language: V (no Rust or Go core)\n' +
		'maturity: pre-1.0; Linux CLI released, desktop backends platform-verified on CI runners\n' +
		'webview.linux: WebKitGTK 4.1 (system)\n' +
		'webview.macos: WKWebView (platform-verified on macOS CI runner)\n' +
		'webview.windows: WebView2 (platform-verified on Windows CI runner; ship WebView2Loader.dll beside the exe)\n' +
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
		'completion' {
			script := completion_script(parsed.shell) or {
				eprintln('error: ${err.msg()}')
				return 2
			}
			print(script)
			return 0
		}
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
		'build' {
			plan := build_plan(parsed.path) or {
				eprintln('error: ${err.msg()}')
				return 1
			}
			if !parsed.json {
				println('building ${plan.project_name} -> ${plan.output}')
			}
			code := run_build_plan(plan)
			if parsed.json {
				println(build_result_json(plan, code == 0, code))
			}
			return code
		}
		'dev' {
			plan := dev_plan(parsed.path) or {
				eprintln('error: ${err.msg()}')
				return 1
			}
			if parsed.json {
				println(dev_plan_json(plan))
				return 0
			}
			println('building ${plan.project_name} -> ${plan.output}')
			build := make_build_plan(plan.project_dir, plan.project_name)
			build_code := run_build_plan(build)
			if build_code != 0 {
				return build_code
			}
			println('running ${plan.output}')
			return run_exec_in(plan.project_dir, plan.run_cmd)
		}
		'bundle' {
			format := if parsed.format == '' { 'bundle' } else { parsed.format }
			plan := bundle_plan_format(parsed.path, format) or {
				eprintln('error: ${err.msg()}')
				return 1
			}
			if parsed.json {
				println(bundle_plan_json(plan))
				return 0
			}
			if plan.format == 'deb' {
				deb_path := run_deb_package_plan(plan) or {
					eprintln('error: ${err.msg()}')
					return 1
				}
				println(deb_path)
				return 0
			}
			written := run_bundle_plan(plan) or {
				eprintln('error: ${err.msg()}')
				return 1
			}
			println('bundled ${plan.package_name} -> ${plan.output}')
			for rel in written {
				println(os.join_path(plan.project_dir, plan.output, rel))
			}
			return 0
		}
		'check' {
			plan := check_plan(parsed.path) or {
				eprintln('error: ${err.msg()}')
				return 1
			}
			if !parsed.json {
				println('checking ${plan.project_name} in ${plan.project_dir}')
			}
			fmt_code := run_exec_in(plan.project_dir, plan.fmt_cmd)
			if fmt_code != 0 {
				if parsed.json {
					println('{"command":"check","ok":false,"stage":"fmt","exit_code":${fmt_code},"project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}"}')
				}
				return fmt_code
			}
			test_code := run_exec_in(plan.project_dir, plan.test_cmd)
			if parsed.json {
				println('{"command":"check","ok":${test_code == 0},"stage":"test","exit_code":${test_code},"project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}"}')
			}
			return test_code
		}
		'inspect' {
			plan := inspect_plan(parsed.path) or {
				eprintln('error: ${err.msg()}')
				return 1
			}
			if parsed.json {
				println(inspect_json(plan))
			} else {
				print(inspect_text(plan))
			}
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
