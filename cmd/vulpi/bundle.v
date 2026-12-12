module main

import os
import vulpi.bundler

// BundlePlan is the pure, testable plan for the bundle command.
pub struct BundlePlan {
pub:
	// command is the subcommand name, always bundle.
	command string = 'bundle'
	// project_dir is the absolute project directory.
	project_dir string
	// project_name is the identifier-safe project name from v.mod.
	project_name string
	// package_name is the bundler package name (lowercased project name).
	package_name string
	// version is the package version from v.mod.
	version string
	// binary is the built binary path relative to project_dir.
	binary string
	// icon is the optional icon path relative to project_dir.
	icon string
	// description is the optional one-line description from v.mod.
	description string
	// output is the bundle output directory relative to project_dir.
	output string = 'target/bundle'
	// files is the bundle plan (relative paths inside output).
	files []string
	// format is 'bundle' (default) or 'deb'.
	format string = 'bundle'
	// deb_file is the .deb file name, only for format 'deb'.
	deb_file string
	// package_output is the directory relative to project_dir that
	// holds the .deb, only for format 'deb'.
	package_output string
	// staging is the Debian staging directory relative to
	// project_dir, only for format 'deb'.
	staging string
}

// parse_vmod_field extracts a quoted or bare field value from v.mod content.
pub fn parse_vmod_field(content string, field string) string {
	prefix := '${field}:'
	for line in content.split('\n') {
		trimmed := line.trim_space()
		if !trimmed.starts_with(prefix) {
			continue
		}
		rest := trimmed[prefix.len..].trim_space()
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

// bundle_icon_candidates lists conventional icon locations, in search order.
pub fn bundle_icon_candidates(project_name string) []string {
	return ['assets/icon.png', 'assets/icon.svg', 'assets/icon.xpm', 'assets/${project_name}.png',
		'assets/${project_name}.svg', 'icon.png', 'icon.svg', 'icon.xpm']
}

// find_bundle_icon returns the first existing conventional icon, or ''.
pub fn find_bundle_icon(project_dir string, project_name string) string {
	for cand in bundle_icon_candidates(project_name) {
		if os.is_file(os.join_path(project_dir, cand)) {
			return cand
		}
	}
	return ''
}

// make_bundle_plan builds a BundlePlan without touching the filesystem.
//
// Defaults chosen because v.mod has no bundle section: version falls
// back to '0.1.0' when v.mod omits it, description comes from the v.mod
// description field (or ''), the binary is the build output
// target/release/<project_name>, and the package name is the sanitized
// project name lowercased (bundler names must start lowercase).
pub fn make_bundle_plan(project_dir string, project_name string, vmod_content string, icon string) !BundlePlan {
	return make_bundle_plan_format(project_dir, project_name, vmod_content, icon, 'bundle')!
}

// make_bundle_plan_format builds a BundlePlan for format 'bundle' or
// 'deb' without touching the filesystem.
pub fn make_bundle_plan_format(project_dir string, project_name string, vmod_content string, icon string, format string) !BundlePlan {
	if format !in ['bundle', 'deb'] {
		return error('unknown format: ${format} (want bundle or deb)')
	}
	version_raw := parse_vmod_field(vmod_content, 'version')
	version := if version_raw != '' { version_raw } else { '0.1.0' }
	cfg := bundler.PackageConfig{
		name:        project_name.to_lower()
		version:     version
		binary:      'target/release/${project_name}'
		icon:        icon
		description: parse_vmod_field(vmod_content, 'description')
	}
	// Validate via the bundler plan so an invalid config errors here,
	// before anything is written.
	if format == 'deb' {
		files := cfg.deb_stage_plan()!
		deb_file := cfg.deb_package_file_name()!
		return BundlePlan{
			project_dir:    project_dir
			project_name:   project_name
			package_name:   cfg.name
			version:        cfg.version
			binary:         cfg.binary
			icon:           cfg.icon
			description:    cfg.description
			output:         'target/package'
			files:          files
			format:         'deb'
			deb_file:       deb_file
			package_output: 'target/package'
			staging:        'target/package/staging'
		}
	}
	files := cfg.bundle_plan()!
	return BundlePlan{
		project_dir:  project_dir
		project_name: project_name
		package_name: cfg.name
		version:      cfg.version
		binary:       cfg.binary
		icon:         cfg.icon
		description:  cfg.description
		files:        files
		format:       'bundle'
	}
}

// bundle_config maps a BundlePlan to a bundler PackageConfig.
pub fn bundle_config(plan BundlePlan) bundler.PackageConfig {
	return bundler.PackageConfig{
		name:        plan.package_name
		version:     plan.version
		binary:      plan.binary
		icon:        plan.icon
		description: plan.description
	}
}

// bundle_plan validates dir and returns its BundlePlan.
pub fn bundle_plan(dir string) !BundlePlan {
	return bundle_plan_format(dir, 'bundle')!
}

// bundle_plan_format validates dir and returns its BundlePlan for
// format 'bundle' or 'deb'.
pub fn bundle_plan_format(dir string, format string) !BundlePlan {
	abs_dir, name := resolve_project(dir)!
	vmod := os.read_file(os.join_path(abs_dir, 'v.mod')) or {
		return error('missing v.mod in project directory: ${abs_dir}')
	}
	icon := find_bundle_icon(abs_dir, name)
	return make_bundle_plan_format(abs_dir, name, vmod, icon, format)!
}

// deb_plan is an alias for bundle_plan_format(dir, 'deb').
pub fn deb_plan(dir string) !BundlePlan {
	return bundle_plan_format(dir, 'deb')!
}

// bundle_plan_json renders a BundlePlan as a JSON object.
//
// The JSON form is a plan only: it never writes a bundle.
pub fn bundle_plan_json(plan BundlePlan) string {
	if plan.format == 'deb' {
		return '{"command":"bundle","format":"deb","project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}","package_name":"${json_escape(plan.package_name)}","version":"${json_escape(plan.version)}","binary":"${json_escape(plan.binary)}","icon":"${json_escape(plan.icon)}","description":"${json_escape(plan.description)}","output":"${json_escape(plan.output)}","package_output":"${json_escape(plan.package_output)}","staging":"${json_escape(plan.staging)}","deb_file":"${json_escape(plan.deb_file)}","files":${json_string_array(plan.files)},"plan_only":true}'
	}
	return '{"command":"bundle","format":"bundle","project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}","package_name":"${json_escape(plan.package_name)}","version":"${json_escape(plan.version)}","binary":"${json_escape(plan.binary)}","icon":"${json_escape(plan.icon)}","description":"${json_escape(plan.description)}","output":"${json_escape(plan.output)}","files":${json_string_array(plan.files)},"plan_only":true}'
}

// run_bundle_plan materializes a BundlePlan into <project>/target/bundle.
//
// It requires the built binary to already exist (run `vulpi build`
// first); bundle does not build. A missing binary errors before the
// bundler writes anything, so no partial bundle is left behind.
pub fn run_bundle_plan(plan BundlePlan) ![]string {
	bin_abs := os.join_path(plan.project_dir, plan.binary)
	if !os.is_file(bin_abs) {
		return error('built binary not found: ${bin_abs} (run `vulpi build ${plan.project_dir}` first)')
	}
	out_dir := os.join_path(plan.project_dir, plan.output)
	return bundle_config(plan).materialize_bundle(plan.project_dir, out_dir)!
}

// run_deb_package_plan builds a real .deb for a deb BundlePlan into
// <project>/target/package and returns its absolute path.
//
// It requires the built binary to already exist (run `vulpi build`
// first). A missing binary, a missing dpkg-deb, or an invalid config
// errors before a .deb is produced, and a failed build removes any
// partial .deb so no partial artifact is left behind.
pub fn run_deb_package_plan(plan BundlePlan) !string {
	if plan.format != 'deb' {
		return error('run_deb_package_plan requires a deb plan (format: ${plan.format})')
	}
	bin_abs := os.join_path(plan.project_dir, plan.binary)
	if !os.is_file(bin_abs) {
		return error('built binary not found: ${bin_abs} (run `vulpi build ${plan.project_dir}` first)')
	}
	staging_abs := os.join_path(plan.project_dir, plan.staging)
	deb_abs := os.join_path(plan.project_dir, plan.package_output, plan.deb_file)
	deb_path := bundle_config(plan).build_deb_package(plan.project_dir, staging_abs) or {
		if os.exists(deb_abs) {
			os.rm(deb_abs) or {}
		}
		return err
	}
	if deb_path != deb_abs {
		return error('built .deb at unexpected path: ${deb_path} (want ${deb_abs})')
	}
	return deb_path
}

// run_bundle_plan_format dispatches on plan.format: 'deb' builds a
// .deb and returns its path in a one-element list; otherwise it
// materializes the default bundle.
pub fn run_bundle_plan_format(plan BundlePlan) ![]string {
	if plan.format == 'deb' {
		return [run_deb_package_plan(plan)!]
	}
	return run_bundle_plan(plan)!
}
