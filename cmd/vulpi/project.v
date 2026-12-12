module main

import os

// BuildPlan is the pure, testable plan for the build command.
pub struct BuildPlan {
pub:
	// command is the subcommand name, always build.
	command string = 'build'
	// project_dir is the absolute project directory.
	project_dir string
	// project_name is the identifier-safe project name from v.mod.
	project_name string
	// output is the binary path relative to project_dir.
	output string
	// build_cmd is the argv array executed in project_dir via os.exec.
	build_cmd []string
}

// DevPlan is the pure, testable plan for the dev command.
pub struct DevPlan {
pub:
	// command is the subcommand name, always dev.
	command string = 'dev'
	// project_dir is the absolute project directory.
	project_dir string
	// project_name is the identifier-safe project name from v.mod.
	project_name string
	// output is the binary path relative to project_dir.
	output string
	// build_cmd is the argv array executed first, in project_dir.
	build_cmd []string
	// run_cmd is the argv array executed after a successful build.
	run_cmd []string
}

// CheckPlan is the pure, testable plan for the check command.
pub struct CheckPlan {
pub:
	// command is the subcommand name, always check.
	command string = 'check'
	// project_dir is the absolute project directory.
	project_dir string
	// project_name is the identifier-safe project name from v.mod.
	project_name string
	// fmt_cmd is the argv array that verifies formatting.
	fmt_cmd []string
	// test_cmd is the argv array that runs project tests.
	test_cmd []string
}

// parse_vmod_name extracts the name value from v.mod content.
pub fn parse_vmod_name(content string) string {
	for line in content.split('\n') {
		trimmed := line.trim_space()
		if !trimmed.starts_with('name:') {
			continue
		}
		rest := trimmed['name:'.len..].trim_space()
		if rest.len >= 2 && (rest[0] == `'` || rest[0] == `"`) {
			quote := rest[0]
			end := rest.index_after(quote.ascii_str(), 1) or { continue }
			return rest[1..end]
		}
		if rest.len > 0 {
			return rest.split_any(' \t,')[0]
		}
	}
	return ''
}

// sanitize_project_name converts a value to an identifier-safe name.
pub fn sanitize_project_name(value string) string {
	mut out := ''
	for c in value.runes() {
		if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`)
			|| c == `_` {
			out += c.str()
		} else {
			out += '_'
		}
	}
	if out == '' {
		return 'app'
	}
	if out[0] >= `0` && out[0] <= `9` {
		return 'app_${out}'
	}
	return out
}

// project_name_from resolves a project name from v.mod content and dir.
pub fn project_name_from(vmod_content string, project_dir string) string {
	raw := parse_vmod_name(vmod_content)
	if raw != '' {
		parts := raw.split('.')
		return sanitize_project_name(parts[parts.len - 1])
	}
	return sanitize_project_name(os.base(project_dir.trim_right('/')))
}

// make_build_plan builds a BuildPlan without touching the filesystem.
pub fn make_build_plan(project_dir string, project_name string) BuildPlan {
	output := 'target/release/${project_name}'
	return BuildPlan{
		project_dir:  project_dir
		project_name: project_name
		output:       output
		build_cmd:    ['v', '-o', output, '.']
	}
}

// make_dev_plan builds a DevPlan without touching the filesystem.
pub fn make_dev_plan(project_dir string, project_name string) DevPlan {
	build := make_build_plan(project_dir, project_name)
	return DevPlan{
		project_dir:  project_dir
		project_name: project_name
		output:       build.output
		build_cmd:    build.build_cmd
		run_cmd:      ['./${build.output}']
	}
}

// make_check_plan builds a CheckPlan without touching the filesystem.
pub fn make_check_plan(project_dir string, project_name string) CheckPlan {
	return CheckPlan{
		project_dir:  project_dir
		project_name: project_name
		fmt_cmd:      ['v', 'fmt', '-verify', '.']
		test_cmd:     ['v', 'test', '.']
	}
}

// has_main_entry reports whether a file listing contains a V entry point.
//
// A listing entry qualifies when it is main.v or any non-test .v file;
// the filesystem resolver additionally scans non-main files for fn main.
pub fn has_main_entry(file_names []string) bool {
	for name in file_names {
		if name == 'main.v' {
			return true
		}
	}
	return false
}

// resolve_project validates a project directory and returns its name.
//
// It guards a missing directory, a missing v.mod, and a missing main
// entry point (main.v, or another .v file that declares fn main).
pub fn resolve_project(dir string) !(string, string) {
	abs_dir := os.abs_path(dir)
	if !os.is_dir(abs_dir) {
		return error('project directory not found: ${dir}')
	}
	vmod_path := os.join_path(abs_dir, 'v.mod')
	if !os.exists(vmod_path) {
		return error('missing v.mod in project directory: ${abs_dir}')
	}
	vmod := os.read_file(vmod_path) or {
		return error('missing v.mod in project directory: ${abs_dir}')
	}
	entries := os.ls(abs_dir) or { return error('cannot list project directory: ${abs_dir}') }
	if !has_main_entry(entries) {
		mut found := false
		for name in entries {
			if !name.ends_with('.v') || name.ends_with('_test.v') {
				continue
			}
			content := os.read_file(os.join_path(abs_dir, name)) or { continue }
			if content.contains('fn main(') {
				found = true
				break
			}
		}
		if !found {
			return error('missing main entry point (main.v or fn main) in project directory: ${abs_dir}')
		}
	}
	return abs_dir, project_name_from(vmod, abs_dir)
}

// build_plan validates dir and returns its BuildPlan.
pub fn build_plan(dir string) !BuildPlan {
	abs_dir, name := resolve_project(dir)!
	return make_build_plan(abs_dir, name)
}

// dev_plan validates dir and returns its DevPlan.
pub fn dev_plan(dir string) !DevPlan {
	abs_dir, name := resolve_project(dir)!
	return make_dev_plan(abs_dir, name)
}

// check_plan validates dir and returns its CheckPlan.
pub fn check_plan(dir string) !CheckPlan {
	abs_dir, name := resolve_project(dir)!
	return make_check_plan(abs_dir, name)
}

// json_string_array renders a string array as a JSON array.
pub fn json_string_array(values []string) string {
	mut parts := []string{}
	for value in values {
		parts << '"${json_escape(value)}"'
	}
	return '[${parts.join(',')}]'
}

// build_plan_json renders a BuildPlan as a JSON object.
pub fn build_plan_json(plan BuildPlan) string {
	return '{"command":"build","project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}","output":"${json_escape(plan.output)}","build_cmd":${json_string_array(plan.build_cmd)}}'
}

// dev_plan_json renders a DevPlan as a JSON object.
//
// The dev JSON form is a plan only: it never builds or runs the binary.
pub fn dev_plan_json(plan DevPlan) string {
	return '{"command":"dev","project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}","output":"${json_escape(plan.output)}","build_cmd":${json_string_array(plan.build_cmd)},"run_cmd":${json_string_array(plan.run_cmd)},"plan_only":true}'
}

// check_plan_json renders a CheckPlan as a JSON object.
pub fn check_plan_json(plan CheckPlan) string {
	return '{"command":"check","project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}","fmt_cmd":${json_string_array(plan.fmt_cmd)},"test_cmd":${json_string_array(plan.test_cmd)}}'
}

// build_result_json renders a completed build result as a JSON object.
pub fn build_result_json(plan BuildPlan, ok bool, exit_code int) string {
	return '{"command":"build","ok":${ok},"exit_code":${exit_code},"project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}","output":"${json_escape(plan.output)}","build_cmd":${json_string_array(plan.build_cmd)}}'
}

// run_exec_in runs an argv array via os.exec inside dir and prints output.
//
// It uses os.exec with an argument array, never a shell string, and it
// restores the caller working directory afterwards.
pub fn run_exec_in(dir string, args []string) int {
	if args.len == 0 {
		return 2
	}
	prev := os.getwd()
	os.chdir(dir) or {
		eprintln('error: cannot enter project directory: ${dir}')
		return 1
	}
	result := os.exec(args)
	if result.output.len > 0 {
		print(result.output)
		if !result.output.ends_with('\n') {
			println('')
		}
	}
	os.chdir(prev) or {}
	return result.exit_code
}

// run_build_plan creates target/release and executes a BuildPlan.
pub fn run_build_plan(plan BuildPlan) int {
	os.mkdir_all(os.join_path(plan.project_dir, 'target', 'release')) or {
		eprintln('error: cannot create target/release in ${plan.project_dir}: ${err.msg()}')
		return 1
	}
	return run_exec_in(plan.project_dir, plan.build_cmd)
}
