// Inspect plan generation for the vulpi command.
module main

import os
import vulpi.platform

// InspectPlan is the pure, testable plan for the inspect command.
pub struct InspectPlan {
pub:
	// command is the subcommand name, always inspect.
	command string = 'inspect'
	// project_dir is the absolute project directory.
	project_dir string
	// project_name is the identifier-safe project name from v.mod.
	project_name string
	// version is the project version from v.mod (bundle fallback applies).
	version string
	// capabilities is the granted list configured in v.mod, in config
	// order and deduplicated. Empty means deny-by-default: no grants.
	capabilities []string
	// bundle_package_name is the bundle package name.
	bundle_package_name string
	// bundle_output is the bundle output directory relative to project_dir.
	bundle_output string
	// bundle_binary is the built binary path relative to project_dir.
	bundle_binary string
	// bundle_files is the bundle plan (relative paths inside bundle_output).
	bundle_files []string
	// webview_backend is the system webview backend for this platform.
	webview_backend string
}

// parse_vmod_capabilities extracts the granted capability names from a
// `capabilities: ['a', 'b']` list in v.mod content, in config order and
// deduplicated. It returns an empty list when v.mod grants none, which
// is the deny-by-default case for every existing project: no new config
// field is introduced, and an absent list grants nothing.
pub fn parse_vmod_capabilities(content string) []string {
	mut out := []string{}
	for line in content.split('\n') {
		trimmed := line.trim_space()
		if !trimmed.starts_with('capabilities:') {
			continue
		}
		start := trimmed.index('[') or { continue }
		end := trimmed.index_after(']', start) or { continue }
		inner := trimmed[start + 1..end]
		for part in inner.split(',') {
			name := part.trim_space().trim('\'"')
			if name != '' && name !in out {
				out << name
			}
		}
	}
	return out
}

// webview_backend_for returns the webview backend name for an OS value,
// or 'unsupported' when the platform has no system webview backend.
pub fn webview_backend_for(os_kind platform.OS) string {
	return platform.webview_engine_for(os_kind) or { 'unsupported' }
}

// current_webview_backend returns the webview backend for this platform.
pub fn current_webview_backend() string {
	return webview_backend_for(platform.detect())
}

// make_inspect_plan builds an InspectPlan from a validated bundle plan,
// v.mod content, and a webview backend, without touching the filesystem.
pub fn make_inspect_plan(bundle BundlePlan, vmod_content string, webview_backend string) InspectPlan {
	return InspectPlan{
		project_dir:         bundle.project_dir
		project_name:        bundle.project_name
		version:             bundle.version
		capabilities:        parse_vmod_capabilities(vmod_content)
		bundle_package_name: bundle.package_name
		bundle_output:       bundle.output
		bundle_binary:       bundle.binary
		bundle_files:        bundle.files
		webview_backend:     webview_backend
	}
}

// inspect_plan validates dir and returns its InspectPlan.
//
// It reuses bundle_plan, so a missing directory, a missing v.mod, a
// missing main entry point, or an invalid bundle config errors before
// anything is printed. Inspect never writes anything.
pub fn inspect_plan(dir string) !InspectPlan {
	bundle := bundle_plan(dir)!
	vmod := os.read_file(os.join_path(bundle.project_dir, 'v.mod')) or {
		return error('missing v.mod in project directory: ${bundle.project_dir}')
	}
	cfg := load_project_config(bundle.project_dir)!
	mut merged := make_inspect_plan(bundle, vmod, current_webview_backend())
	if cfg.capabilities.len > 0 {
		mut caps := merged.capabilities.clone()
		for c in cfg.capabilities {
			if c !in caps {
				caps << c
			}
		}
		return InspectPlan{
			...merged
			capabilities: caps
		}
	}
	return merged
}

// inspect_json renders an InspectPlan as one JSON object with stable
// key order, following the existing JSON helpers in this package.
pub fn inspect_json(plan InspectPlan) string {
	return '{"command":"inspect","project_dir":"${json_escape(plan.project_dir)}","project_name":"${json_escape(plan.project_name)}","version":"${json_escape(plan.version)}","capabilities":${json_string_array(plan.capabilities)},"bundle_package_name":"${json_escape(plan.bundle_package_name)}","bundle_output":"${json_escape(plan.bundle_output)}","bundle_binary":"${json_escape(plan.bundle_binary)}","bundle_files":${json_string_array(plan.bundle_files)},"webview_backend":"${json_escape(plan.webview_backend)}"}'
}

// inspect_text renders an InspectPlan as deterministic plain text with
// the same fields as inspect_json.
pub fn inspect_text(plan InspectPlan) string {
	granted := if plan.capabilities.len > 0 {
		plan.capabilities.join(', ')
	} else {
		'none'
	}
	return 'name: ${plan.project_name}\n' +
		'version: ${plan.version}\n' +
		'capabilities: ${granted}\n' +
		'bundle: package=${plan.bundle_package_name} output=${plan.bundle_output} binary=${plan.bundle_binary} files=${plan.bundle_files.join(',')}\n' +
		'webview: ${plan.webview_backend}\n'
}
