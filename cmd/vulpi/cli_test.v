module main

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

fn test_text_outputs_cover_policy() {
	assert help_text().contains('doctor')
	assert info_text().contains('WebKitGTK 4.1')
	assert info_text().contains('MIT')
	assert capabilities_text().contains('deny-by-default')
	assert capabilities_text().contains('denied')
}
