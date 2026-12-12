module main

import os

fn test_parse_args_defaults_to_help() {
	parsed := parse_args([]string{})!
	assert parsed.command == 'help'
	assert parsed.json == false
}

fn test_parse_args_doctor_json() {
	parsed := parse_args(['doctor', '--json'])!
	assert parsed.command == 'doctor'
	assert parsed.json == true
}

fn test_parse_args_json_before_command() {
	parsed := parse_args(['--json', 'doctor'])!
	assert parsed.command == 'doctor'
	assert parsed.json == true
}

fn test_parse_args_capabilities() {
	parsed := parse_args(['capabilities'])!
	assert parsed.command == 'capabilities'
	assert parsed.json == false
}

fn test_parse_args_help_flags() {
	assert parse_args(['--help'])!.command == 'help'
	assert parse_args(['-h'])!.command == 'help'
	assert parse_args(['help'])!.command == 'help'
}

fn test_parse_args_unknown_command() {
	parse_args(['bogus']) or {
		assert err.msg().contains('unknown command')
		return
	}
	assert false, 'expected unknown command error'
}

fn test_parse_args_unknown_flag() {
	parse_args(['doctor', '--bogus']) or {
		assert err.msg().contains('unknown flag')
		return
	}
	assert false, 'expected unknown flag error'
}

fn test_doctor_json_escapes_and_reports() {
	checks := [Check{
		name:   'v_version'
		ok:     true
		detail: 'V 0.5.3 "test"'
	}, Check{
		name:   'display'
		ok:     false
		detail: 'DISPLAY is not set'
	}]
	out := doctor_json(checks)
	assert out.contains('"command":"doctor"')
	assert out.contains('"ok":false')
	assert out.contains('\\"test\\"')
	assert doctor_ok(checks) == false
}

fn test_parse_args_build_dev_check() {
	assert parse_args(['build'])!.command == 'build'
	assert parse_args(['build'])!.path == '.'
	assert parse_args(['dev'])!.command == 'dev'
	assert parse_args(['check'])!.command == 'check'
	b := parse_args(['build', '/tmp/myapp', '--json'])!
	assert b.command == 'build' && b.json && b.path == '/tmp/myapp'
	d := parse_args(['--json', 'dev', 'examples/minimal'])!
	assert d.command == 'dev' && d.json && d.path == 'examples/minimal'
	c := parse_args(['check', '.'])!
	assert c.command == 'check' && !c.json && c.path == '.'
}

fn test_parse_args_extra_arg_rejected() {
	parse_args(['build', 'a', 'b']) or {
		assert err.msg().contains('unexpected argument')
		return
	}
	assert false, 'expected unexpected argument error'
}

fn test_parse_args_project_path_rejected_for_info() {
	parse_args(['info', 'somewhere']) or {
		assert err.msg().contains('unexpected argument')
		return
	}
	assert false, 'expected unexpected argument error'
}

fn test_vmod_and_sanitize_names() {
	assert parse_vmod_name("Module {\n\tname: 'my-app'\n\tversion: '0.1.0'\n}\n") == 'my-app'
	assert parse_vmod_name('Module {\n\tname: "cool_app"\n}\n') == 'cool_app'
	assert parse_vmod_name('Module {\n}\n') == ''
	assert sanitize_project_name('my-app') == 'my_app'
	assert sanitize_project_name('9lives') == 'app_9lives'
	assert sanitize_project_name('') == 'app'
	assert project_name_from("Module {\n\tname: 'vulpi.platform'\n}\n", '/tmp/x') == 'platform'
	assert project_name_from('', '/tmp/my-app') == 'my_app'
}

fn test_build_plan_json() {
	plan := make_build_plan('/tmp/myapp', 'myapp')
	assert plan.output == 'target/release/myapp'
	assert plan.build_cmd == ['v', '-o', 'target/release/myapp', '.']
	out := build_plan_json(plan)
	assert out.contains('"command":"build"')
	assert out.contains('"project_name":"myapp"')
	assert out.contains('"output":"target/release/myapp"')
	assert out.contains('"build_cmd":["v","-o","target/release/myapp","."]')
	assert build_result_json(plan, true, 0).contains('"ok":true')
}

fn test_dev_plan_json_is_plan_only() {
	plan := make_dev_plan('/tmp/myapp', 'myapp')
	assert plan.run_cmd == ['./target/release/myapp']
	out := dev_plan_json(plan)
	assert out.contains('"command":"dev"')
	assert out.contains('"plan_only":true')
	assert out.contains('"run_cmd":["./target/release/myapp"]')
}

fn test_check_plan_json() {
	plan := make_check_plan('/tmp/myapp', 'myapp')
	assert plan.fmt_cmd == ['v', 'fmt', '-verify', '.']
	assert plan.test_cmd == ['v', 'test', '.']
	out := check_plan_json(plan)
	assert out.contains('"command":"check"')
	assert out.contains('"fmt_cmd":["v","fmt","-verify","."]')
	assert out.contains('"test_cmd":["v","test","."]')
}

fn test_has_main_entry() {
	assert has_main_entry(['v.mod', 'main.v'])
	assert !has_main_entry(['v.mod', 'app.v'])
}

fn test_parse_args_bundle() {
	assert parse_args(['bundle'])!.command == 'bundle'
	assert parse_args(['bundle'])!.path == '.'
	b := parse_args(['bundle', '/tmp/myapp', '--json'])!
	assert b.command == 'bundle' && b.json && b.path == '/tmp/myapp'
	j := parse_args(['--json', 'bundle', 'examples/minimal'])!
	assert j.command == 'bundle' && j.json && j.path == 'examples/minimal'
	assert help_text().contains('bundle [path]')
	assert info_text().contains('version: 0.12.0')
}

// make_bundle_fixture creates a temp project; with_binary/with_icon toggle sources.
fn make_bundle_fixture(root string, version string, with_binary bool, with_icon bool) !string {
	os.rmdir_all(root) or {}
	proj := os.join_path(root, 'proj')
	os.mkdir_all(os.join_path(proj, 'target', 'release'))!
	os.mkdir_all(os.join_path(proj, 'assets'))!
	os.write_file(os.join_path(proj, 'v.mod'),
		"Module {\n\tname: 'myapp'\n\tversion: '${version}'\n\tdescription: 'My app'\n}\n")!
	os.write_file(os.join_path(proj, 'main.v'), 'module main\nfn main() {}\n')!
	if with_binary {
		os.write_file(os.join_path(proj, 'target', 'release', 'myapp'), 'binary-bytes')!
	}
	if with_icon {
		os.write_file(os.join_path(proj, 'assets', 'icon.png'), 'icon-bytes')!
	}
	return proj
}

fn test_bundle_json_plan_writes_nothing() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-bundle-json')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, '1.2.3', true, true)!
	plan := bundle_plan(proj)!
	assert plan.package_name == 'myapp'
	assert plan.version == '1.2.3'
	assert plan.binary == 'target/release/myapp'
	assert plan.icon == 'assets/icon.png'
	assert plan.files == ['bin/myapp', 'share/applications/myapp.desktop',
		'share/icons/hicolor/256x256/apps/icon.png']
	out := bundle_plan_json(plan)
	assert out.contains('"command":"bundle"')
	assert out.contains('"plan_only":true')
	assert out.contains('"output":"target/bundle"')
	// JSON plan mode is render-only in run_cli; planning must not write.
	assert !os.exists(os.join_path(proj, 'target', 'bundle'))
}

fn test_bundle_invalid_config_writes_nothing() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-bundle-invalid')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, 'not-semver', true, false)!
	bundle_plan(proj) or {
		assert err.msg().contains('version')
		assert !os.exists(os.join_path(proj, 'target', 'bundle'))
		return
	}
	assert false, 'expected invalid version to be denied'
}

fn test_bundle_missing_binary_writes_nothing() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-bundle-missing')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, '1.0.0', false, false)!
	plan := bundle_plan(proj)!
	run_bundle_plan(plan) or {
		assert err.msg().contains('built binary not found')
		assert err.msg().contains('vulpi build')
		assert !os.exists(os.join_path(proj, 'target', 'bundle'))
		return
	}
	assert false, 'expected missing binary to be denied'
}

fn test_bundle_materialize_happy_path() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-bundle-happy')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, '1.2.3', true, true)!
	plan := bundle_plan(proj)!
	written := run_bundle_plan(plan)!
	assert written == plan.files
	out := os.join_path(proj, 'target', 'bundle')
	assert os.read_file(os.join_path(out, 'bin', 'myapp'))! == 'binary-bytes'
	$if !windows {
		assert os.is_executable(os.join_path(out, 'bin', 'myapp'))
	}
	assert os.read_file(os.join_path(out, 'share', 'applications', 'myapp.desktop'))!.contains('Name=myapp')
	assert os.read_file(os.join_path(out, 'share', 'icons', 'hicolor', '256x256', 'apps',
		'icon.png'))! == 'icon-bytes'
}

fn test_parse_args_bundle_format_deb() {
	assert parse_args(['bundle', '--format', 'deb'])!.format == 'deb'
	assert parse_args(['bundle', '--format=deb'])!.format == 'deb'
	b := parse_args(['bundle', '/tmp/myapp', '--format', 'deb', '--json'])!
	assert b.command == 'bundle' && b.json && b.path == '/tmp/myapp' && b.format == 'deb'
	j := parse_args(['--json', '--format', 'deb', 'bundle', 'examples/minimal'])!
	assert j.command == 'bundle' && j.format == 'deb' && j.path == 'examples/minimal'
	assert parse_args(['bundle'])!.format == ''
	assert help_text().contains('--format deb')
}

fn test_parse_args_bundle_format_rejected() {
	parse_args(['bundle', '--format', 'zip']) or {
		assert err.msg().contains('unknown format')
		return
	}
	assert false, 'expected unknown format error'
}

fn test_parse_args_format_requires_value_and_bundle() {
	parse_args(['bundle', '--format']) or {
		assert err.msg().contains('--format requires a value')
		parse_args(['build', '--format', 'deb']) or {
			assert err.msg().contains('--format is only valid with bundle')
			return
		}
		assert false, 'expected format-only-with-bundle error'
	}
	assert false, 'expected missing format value error'
}

fn test_deb_json_plan_writes_nothing() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-deb-json')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, '1.2.3', true, true)!
	plan := bundle_plan_format(proj, 'deb')!
	assert plan.format == 'deb'
	assert plan.deb_file == 'myapp_1.2.3_amd64.deb'
	assert plan.deb_file == bundle_config(plan).deb_package_file_name()!
	assert plan.package_output == 'target/package'
	assert plan.output == 'target/package'
	out := bundle_plan_json(plan)
	assert out.contains('"command":"bundle"')
	assert out.contains('"format":"deb"')
	assert out.contains('"deb_file":"myapp_1.2.3_amd64.deb"')
	assert out.contains('"plan_only":true')
	assert !os.exists(os.join_path(proj, 'target', 'package'))
	assert !os.exists(os.join_path(proj, 'target', 'bundle'))
}

fn test_deb_invalid_project_errors() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-deb-invalid')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, 'not-semver', true, false)!
	bundle_plan_format(proj, 'deb') or {
		assert err.msg().contains('version')
		assert !os.exists(os.join_path(proj, 'target', 'package'))
		bundle_plan_format('/nonexistent-vulpi-proj', 'deb') or {
			assert err.msg().contains('not found') || err.msg().contains('missing v.mod')
			return
		}
		assert false, 'expected missing project error'
	}
	assert false, 'expected invalid version to be denied'
}

fn test_deb_missing_binary_writes_no_deb() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-deb-missing')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, '1.0.0', false, false)!
	plan := bundle_plan_format(proj, 'deb')!
	run_deb_package_plan(plan) or {
		assert err.msg().contains('built binary not found')
		assert !os.exists(os.join_path(proj, 'target', 'package', plan.deb_file))
		return
	}
	assert false, 'expected missing binary to be denied'
}

fn test_deb_package_linux() {
	$if linux {
		if os.find_abs_path_of_executable('dpkg-deb') or { '' } == '' {
			return
		}
		root := os.join_path(os.temp_dir(), 'vulpi-cli-deb-linux')
		defer {
			os.rmdir_all(root) or {}
		}
		proj := make_bundle_fixture(root, '1.2.3', true, true)!
		plan := bundle_plan_format(proj, 'deb')!
		deb_path := run_deb_package_plan(plan)!
		assert deb_path == os.join_path(proj, 'target', 'package', 'myapp_1.2.3_amd64.deb')
		assert os.base(deb_path) == bundle_config(plan).deb_package_file_name()!
		assert os.is_file(deb_path)
		assert os.file_size(deb_path) > 0
	}
}

fn test_parse_args_completion() {
	b := parse_args(['completion', 'bash'])!
	assert b.command == 'completion' && b.shell == 'bash'
	z := parse_args(['completion', 'zsh'])!
	assert z.command == 'completion' && z.shell == 'zsh'
	assert help_text().contains('completion <bash|zsh>')
}

fn test_parse_args_completion_missing_shell() {
	parse_args(['completion']) or {
		assert err.msg().contains('completion requires a shell')
		assert err.msg().contains('bash')
		assert err.msg().contains('zsh')
		return
	}
	assert false, 'expected missing shell error'
}

fn test_completion_bash_contains_every_command() {
	out := completion_script('bash')!
	for cmd in cli_commands() {
		assert out.contains(cmd), 'bash completion missing ${cmd}'
	}
	assert out.contains('complete -F _vulpi vulpi')
	assert out.contains('--json')
	assert out.contains('--format')
	assert out.contains('bundle deb')
	assert out.contains('bash zsh')
	assert completion_script('bash')! == out
}

fn test_completion_zsh_contains_every_command() {
	out := completion_script('zsh')!
	for cmd in cli_commands() {
		assert out.contains(cmd), 'zsh completion missing ${cmd}'
	}
	assert out.contains('#compdef vulpi')
	assert out.contains('--json')
	assert out.contains('--format')
	assert out.contains('bundle deb')
	assert out.contains('bash zsh')
	assert completion_script('zsh')! == out
}

fn test_completion_unknown_shell_rejected() {
	completion_script('fish') or {
		assert err.msg().contains('unknown shell: fish')
		assert err.msg().contains('bash or zsh')
		parse_args(['completion', 'fish']) or {
			assert err.msg().contains('unknown shell: fish')
			return
		}
		assert false, 'expected parse unknown shell error'
	}
	assert false, 'expected unknown shell error'
}

fn test_parse_args_inspect() {
	assert parse_args(['inspect'])!.command == 'inspect'
	assert parse_args(['inspect'])!.path == '.'
	b := parse_args(['inspect', '/tmp/myapp', '--json'])!
	assert b.command == 'inspect' && b.json && b.path == '/tmp/myapp'
	j := parse_args(['--json', 'inspect', 'examples/minimal'])!
	assert j.command == 'inspect' && j.json && j.path == 'examples/minimal'
	assert help_text().contains('inspect [path]')
}

fn test_parse_vmod_capabilities() {
	assert parse_vmod_capabilities("Module {\n\tname: 'myapp'\n}\n") == []string{}
	assert parse_vmod_capabilities("Module {\n\tcapabilities: ['fs.read', 'net.fetch']\n}\n") == [
		'fs.read',
		'net.fetch',
	]
	assert parse_vmod_capabilities('Module {\n\tcapabilities: ["fs.read", \'fs.read\']\n}\n') == [
		'fs.read',
	]
}

fn test_inspect_fixture_project() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-inspect')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, '1.2.3', true, true)!
	plan := inspect_plan(proj)!
	assert plan.project_name == 'myapp'
	assert plan.version == '1.2.3'
	assert plan.capabilities == []string{}
	assert plan.bundle_package_name == 'myapp'
	assert plan.bundle_output == 'target/bundle'
	assert plan.bundle_files.contains('bin/myapp')
	assert plan.webview_backend == current_webview_backend()
	$if linux {
		assert plan.webview_backend == 'WebKitGTK 4.1'
	}
	text := inspect_text(plan)
	assert text.contains('name: myapp')
	assert text.contains('version: 1.2.3')
	assert text.contains('capabilities: none')
	assert text.contains('bundle: package=myapp output=target/bundle')
	assert text.contains('webview: ${plan.webview_backend}')
	out := inspect_json(plan)
	assert out.contains('"command":"inspect"')
	assert out.contains('"project_name":"myapp"')
	assert out.contains('"version":"1.2.3"')
	assert out.contains('"capabilities":[]')
	assert out.contains('"bundle_output":"target/bundle"')
	assert out.contains('"webview_backend":"${plan.webview_backend}"')
	assert inspect_json(plan) == out
	assert !os.exists(os.join_path(proj, 'target', 'bundle'))
}

fn test_inspect_configured_capabilities() {
	root := os.join_path(os.temp_dir(), 'vulpi-cli-inspect-caps')
	defer {
		os.rmdir_all(root) or {}
	}
	proj := make_bundle_fixture(root, '1.2.3', true, false)!
	os.write_file(os.join_path(proj, 'v.mod'),
		"Module {\n\tname: 'myapp'\n\tversion: '1.2.3'\n\tcapabilities: ['fs.read', 'net.fetch']\n}\n")!
	plan := inspect_plan(proj)!
	assert plan.capabilities == ['fs.read', 'net.fetch']
	assert inspect_text(plan).contains('capabilities: fs.read, net.fetch')
	assert inspect_json(plan).contains('"capabilities":["fs.read","net.fetch"]')
}

fn test_inspect_outside_project_errors() {
	inspect_plan('/nonexistent-vulpi-proj') or {
		assert err.msg().contains('not found') || err.msg().contains('missing v.mod')
		root := os.join_path(os.temp_dir(), 'vulpi-cli-inspect-empty')
		defer {
			os.rmdir_all(root) or {}
		}
		os.mkdir_all(root) or { assert false, 'mkdir failed' }
		inspect_plan(root) or {
			assert err.msg().contains('missing v.mod')
			return
		}
		assert false, 'expected missing v.mod error'
	}
	assert false, 'expected missing project error'
}

fn test_text_outputs_cover_policy() {
	assert help_text().contains('doctor')
	assert info_text().contains('WebKitGTK 4.1')
	assert info_text().contains('MIT')
	assert capabilities_text().contains('deny-by-default')
	assert capabilities_text().contains('denied')
}
