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
	assert info_text().contains('version: 0.11.0')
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

fn test_text_outputs_cover_policy() {
	assert help_text().contains('doctor')
	assert info_text().contains('WebKitGTK 4.1')
	assert info_text().contains('MIT')
	assert capabilities_text().contains('deny-by-default')
	assert capabilities_text().contains('denied')
}
