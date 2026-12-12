// Module vulpi.plugins.paths resolves standard OS application and user
// directories plus scoped resource resolution (`paths.resolve_resource`,
// `paths.resource_dir`, `paths.executable_dir`, `paths.app_data_dir`,
// `paths.app_config_dir`, `paths.app_cache_dir`, `paths.app_log_dir`,
// `paths.home_dir`, `paths.temp_dir`).
module paths

import os
import vulpi.plugins.fs

// PathResolver computes canonical application, OS standard, and resource paths.
pub struct PathResolver {
pub mut:
	// root_config holds the underlying directory layout for `app_id`.
	root_config fs.RootConfig
	// executable_dir overrides `os.dir(os.executable())` when set.
	executable_dir string
}

// new_path_resolver creates a `PathResolver` with OS defaults for `app_id`.
pub fn new_path_resolver(app_id string) PathResolver {
	mut cfg := fs.default_root_config(app_id)
	$if macos {
		exe := os.executable()
		// Resolve Contents/Resources when running inside a `.app` bundle.
		if exe.contains('.app/Contents/MacOS/') {
			bundle_res := os.join_path(os.dir(os.dir(exe)), 'Resources')
			if os.is_dir(bundle_res) {
				cfg.resource_dir = bundle_res
			}
		}
	}
	return PathResolver{
		root_config:    cfg
		executable_dir: os.dir(os.executable())
	}
}

// resolve_resource safely resolves a relative resource path inside `resource_dir`,
// rejecting `..` traversal, null bytes, and absolute paths.
pub fn (p PathResolver) resolve_resource(rel string) !string {
	cleaned := fs.clean_relative(rel)!
	res_root := p.resource_dir()
	if res_root == '' {
		return error('vulpi.plugins.paths: resource_dir is not configured')
	}
	if cleaned == '' {
		return res_root
	}
	return os.join_path(res_root, cleaned)
}

// resource_dir returns the application bundled resource directory.
pub fn (p PathResolver) resource_dir() string {
	if p.root_config.resource_dir != '' {
		return p.root_config.resource_dir
	}
	return p.executable_dir()
}

// executable_dir returns the directory containing the running executable.
pub fn (p PathResolver) executable_dir() string {
	if p.executable_dir != '' {
		return p.executable_dir
	}
	return os.dir(os.executable())
}

// app_data_dir returns the per-app persistent data directory.
pub fn (p PathResolver) app_data_dir() string {
	return p.root_config.app_data_dir
}

// app_config_dir returns the per-app configuration directory.
pub fn (p PathResolver) app_config_dir() string {
	return p.root_config.app_config_dir
}

// app_cache_dir returns the per-app cache directory.
pub fn (p PathResolver) app_cache_dir() string {
	return p.root_config.app_cache_dir
}

// app_log_dir returns the per-app log directory.
pub fn (p PathResolver) app_log_dir() string {
	return p.root_config.app_log_dir
}

// home_dir returns the current user's home directory.
pub fn (p PathResolver) home_dir() string {
	if p.root_config.home_dir != '' {
		return p.root_config.home_dir
	}
	return os.home_dir()
}

// temp_dir returns the OS temporary directory.
pub fn (p PathResolver) temp_dir() string {
	if p.root_config.temp_dir != '' {
		return p.root_config.temp_dir
	}
	return os.temp_dir().trim_right('/\\')
}
