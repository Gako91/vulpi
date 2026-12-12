module main

import os

// Check is one doctor check result.
pub struct Check {
pub:
	// name is the identifier-safe check name.
	name string
	// ok reports whether the check passed.
	ok bool
	// detail is a short human-readable observation.
	detail string
}

// json_escape escapes a string for inclusion in a JSON string value.
pub fn json_escape(s string) string {
	mut out := ''
	for c in s.runes() {
		match c {
			`"` { out += '\\"' }
			`\\` { out += '\\\\' }
			`\n` { out += '\\n' }
			`\r` { out += '\\r' }
			`\t` { out += '\\t' }
			else { out += c.str() }
		}
	}
	return out
}

// run_command runs a command through os.exec and returns its first line.
fn run_command(args []string) (bool, string) {
	result := os.exec(args)
	detail := result.output.trim_space().split('\n')[0].trim_space()
	return result.exit_code == 0, detail
}

// run_doctor runs every doctor check and returns the results in order.
//
// This is the only part of the CLI that executes external commands.
pub fn run_doctor() []Check {
	mut checks := []Check{}
	v_ok, v_detail := run_command(['v', 'version'])
	checks << Check{
		name:   'v_version'
		ok:     v_ok
		detail: v_detail
	}
	gtk_ok, gtk_detail := run_command(['pkg-config', '--modversion', 'gtk+-3.0'])
	checks << Check{
		name:   'pkg_config_gtk_3_0'
		ok:     gtk_ok
		detail: if gtk_ok { 'gtk+-3.0 ${gtk_detail}' } else { 'gtk+-3.0 not found by pkg-config' }
	}
	webkit_ok, webkit_detail := run_command(['pkg-config', '--modversion', 'webkit2gtk-4.1'])
	checks << Check{
		name:   'pkg_config_webkit2gtk_4_1'
		ok:     webkit_ok
		detail: if webkit_ok {
			'webkit2gtk-4.1 ${webkit_detail}'
		} else {
			'webkit2gtk-4.1 not found by pkg-config'
		}
	}
	display := os.getenv('DISPLAY')
	checks << Check{
		name:   'display'
		ok:     display != ''
		detail: if display != '' { display } else { 'DISPLAY is not set' }
	}
	return checks
}

// doctor_ok reports whether every check passed.
pub fn doctor_ok(checks []Check) bool {
	for check in checks {
		if !check.ok {
			return false
		}
	}
	return true
}

// doctor_json renders doctor checks as a JSON object.
pub fn doctor_json(checks []Check) string {
	mut parts := []string{}
	for check in checks {
		parts << '{"name":"${json_escape(check.name)}","ok":${check.ok},"detail":"${json_escape(check.detail)}"}'
	}
	return '{"command":"doctor","ok":${doctor_ok(checks)},"checks":[${parts.join(',')}]}'
}

// doctor_text renders doctor checks as plain text.
pub fn doctor_text(checks []Check) string {
	mut out := 'vulpi doctor\n'
	for check in checks {
		status := if check.ok { 'ok' } else { 'FAIL' }
		out += '  [${status}] ${check.name}: ${check.detail}\n'
	}
	out += if doctor_ok(checks) { 'result: ok\n' } else { 'result: FAIL\n' }
	return out
}
